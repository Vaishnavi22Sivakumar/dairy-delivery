// Admin panel API.
const express = require('express');
const db = require('../db');
const time = require('../lib/time');
const { ah, badRequest, notFound, conflict } = require('../lib/errors');
const v = require('../lib/validate');
const { requireAuth } = require('../middleware/auth');
const { getSettings, updateSetting } = require('../services/settings');
const { ensureDayState, demandFor } = require('../services/orders');
const { applyWalletTx } = require('../services/wallet');
const { notify } = require('../services/notify');
const complaints = require('../services/complaints');

const router = express.Router();
router.use(requireAuth('admin'));

const MAX_RUPEES = 100000; // ₹1,00,000: well above any real price or adjustment
const rupeesToPaise = (val, name) => {
  const r = typeof val === 'string' && val.trim() !== '' ? Number(val) : val;
  if (typeof r !== 'number' || !Number.isFinite(r) || r <= 0 || r > MAX_RUPEES) {
    throw badRequest(`${name} must be an amount in rupees above 0 and up to ${MAX_RUPEES}`);
  }
  if (Math.round(r * 100) !== Number((r * 100).toFixed(6))) throw badRequest(`${name} can have at most 2 decimal places`);
  return Math.round(r * 100);
};

function productFields(b, partial) {
  const opt = partial ? { required: false } : {};
  return {
    name: b.name !== undefined || !partial ? v.str(b.name, 'name', { min: 2, max: 60, ...opt }) : null,
    unit: b.unit !== undefined || !partial ? v.str(b.unit, 'unit', { max: 30, ...opt }) : null,
    category: b.category !== undefined ? v.str(b.category, 'category', { max: 30 }).toLowerCase() : (partial ? null : 'milk'),
    price: b.price !== undefined || !partial ? rupeesToPaise(b.price, 'price') : null,
    active: b.is_active !== undefined ? v.bool(b.is_active, 'is_active') : (partial ? null : true),
  };
}

async function assertUniqueProduct(name, unit, exceptId = 0) {
  const { rows: [dup] } = await db.query(
    'SELECT id FROM products WHERE lower(name) = lower($1) AND lower(unit) = lower($2) AND id <> $3', [name, unit, exceptId],
  );
  if (dup) throw conflict('duplicate', `${name} (${unit}) already exists. Edit that product instead.`, { id: dup.id });
}

// ---------- Products ----------
router.get('/products', ah(async (_req, res) => {
  const { rows } = await db.query('SELECT * FROM products ORDER BY id');
  res.json(rows);
}));

router.post('/products', ah(async (req, res) => {
  const { name, unit, category, price, active } = productFields(req.body || {}, false);
  await assertUniqueProduct(name, unit);
  const { rows: [p] } = await db.query(
    'INSERT INTO products (name, unit, price, category, is_active) VALUES ($1, $2, $3, $4, $5) RETURNING *',
    [name, unit, price, category, active],
  );
  res.status(201).json(p);
}));

// Price changes apply to orders locked after the change; locked orders keep their price.
router.patch('/products/:id', ah(async (req, res) => {
  const productId = v.id(req.params.id, 'product id');
  const { name, unit, category, price, active } = productFields(req.body || {}, true);
  if ([name, unit, category, price, active].every((x) => x == null)) throw badRequest('Nothing to update');
  const { rows: [cur] } = await db.query('SELECT * FROM products WHERE id = $1', [productId]);
  if (!cur) throw notFound('Product not found');
  if (name || unit) await assertUniqueProduct(name || cur.name, unit || cur.unit, productId);
  const { rows: [p] } = await db.query(
    `UPDATE products SET name = COALESCE($2, name), unit = COALESCE($3, unit), price = COALESCE($4, price),
       category = COALESCE($5, category), is_active = COALESCE($6, is_active) WHERE id = $1 RETURNING *`,
    [productId, name, unit, price, category, active],
  );
  if (!p) throw notFound('Product not found');
  res.json(p);
}));

// ---------- Customers ----------
router.get('/customers', ah(async (_req, res) => {
  const today = time.istDate();
  const { rows } = await db.query(
    `SELECT u.id, u.name, u.phone, c.address, c.wallet_balance, c.payment_mode, c.rider_id, r.name AS rider_name, c.route_order,
       c.delivery_instructions,
       COALESCE(json_agg(json_build_object('id', s.id, 'product', p.name, 'unit', p.unit, 'quantity', s.quantity,
         'frequency', s.frequency, 'weekdays', s.weekdays, 'start_date', s.start_date, 'end_date', s.end_date))
         FILTER (WHERE s.id IS NOT NULL), '[]') AS subscriptions
     FROM users u JOIN customers c ON c.user_id = u.id
     LEFT JOIN users r ON r.id = c.rider_id
     LEFT JOIN subscriptions s ON s.customer_id = u.id AND (s.end_date IS NULL OR s.end_date >= $1)
     LEFT JOIN products p ON p.id = s.product_id
     GROUP BY u.id, c.user_id, r.name ORDER BY u.id`, [today],
  );
  res.json(rows);
}));

async function customerOr404(rawId) {
  const customerId = v.id(rawId, 'customer id');
  const { rows: [c] } = await db.query('SELECT user_id FROM customers WHERE user_id = $1', [customerId]);
  if (!c) throw notFound('Customer not found');
  return customerId;
}

router.get('/customers/:id/wallet', ah(async (req, res) => {
  const customerId = await customerOr404(req.params.id);
  const { rows } = await db.query(
    'SELECT * FROM wallet_transactions WHERE customer_id = $1 ORDER BY created_at DESC, id DESC LIMIT 200', [customerId],
  );
  res.json(rows);
}));

// Manual credit or debit. A reason is required and stored on the ledger line.
// The app sends a request_id so a double-click can't apply it twice.
router.post('/customers/:id/wallet', ah(async (req, res) => {
  const customerId = await customerOr404(req.params.id);
  const { type } = req.body;
  if (!['credit', 'debit'].includes(type)) throw badRequest('type must be credit or debit');
  const reason = v.str(req.body.reason, 'reason', { min: 3, max: 200 });
  const requestId = v.str(req.body.request_id == null ? null : String(req.body.request_id), 'request_id', { max: 100 });
  const amount = rupeesToPaise(req.body.amount, 'amount');

  const result = await db.withTransaction(async (client) => {
    const r = await applyWalletTx(client, {
      customerId,
      amount: type === 'credit' ? amount : -amount,
      type: type === 'credit' ? 'admin_credit' : 'admin_debit',
      description: `${type === 'credit' ? 'Credit' : 'Debit'} by admin: ${String(reason).trim()}`,
      key: `admin:${req.user.id}:${requestId}`,
      meta: { admin_id: req.user.id, reason },
      // A manual debit can't take the wallet below zero; deliveries never run on credit either.
      allowNegative: type === 'credit',
    });
    if (r.applied) {
      await notify(client, customerId, type === 'credit' ? 'Wallet credited' : 'Wallet debited',
        `₹${(amount / 100).toFixed(2)} ${type === 'credit' ? 'added to' : 'deducted from'} your wallet: ${reason}`);
    }
    return r;
  });
  res.json({ applied: result.applied, transaction: result.tx });
}));

// Switch a customer between prepaid wallet and cash on delivery. Body: { payment_mode: 'wallet' | 'cod' }
// Takes effect from the next order lock (COD customers are not skipped for low balance).
router.put('/customers/:id/payment-mode', ah(async (req, res) => {
  const customerId = await customerOr404(req.params.id);
  const mode = req.body && req.body.payment_mode;
  if (!['wallet', 'cod'].includes(mode)) throw badRequest('payment_mode must be wallet or cod');
  const { rows: [c] } = await db.query(
    'UPDATE customers SET payment_mode = $2 WHERE user_id = $1 RETURNING user_id AS id, payment_mode, wallet_balance', [customerId, mode],
  );
  res.json(c);
}));

// ---------- Complaints ----------
// Razorpay recharges with the gateway's view: status, method, failure reason,
// how many wallet credits each order produced (must be 0 or 1) and which
// webhook events Razorpay delivered for it. For support and audits.
router.get('/payments', ah(async (req, res) => {
  const { rows } = await db.query(
    `SELECT p.razorpay_order_id AS "orderId", p.razorpay_payment_id AS "paymentId", p.customer_id AS "customerId",
            u.phone, p.amount, p.bonus, p.status, p.method, p.failure_reason AS reason,
            p.created_at AS "createdAt", p.paid_at AS "paidAt", p.acknowledged_at AS "acknowledgedAt",
            (SELECT COUNT(*)::int FROM wallet_transactions w WHERE w.idempotency_key = 'razorpay:' || p.razorpay_order_id) AS credits,
            COALESCE((SELECT json_agg(e.event ORDER BY e.received_at) FROM razorpay_events e WHERE e.order_id = p.razorpay_order_id), '[]') AS webhooks
     FROM payments p JOIN users u ON u.id = p.customer_id
     ORDER BY p.created_at DESC LIMIT 100`,
  );
  res.json(rows);
}));

router.get('/complaints', ah(async (req, res) => res.json(await complaints.listForAdmin(req.query.status))));

router.get('/complaints/:id/photo', ah(async (req, res) => {
  const p = await complaints.photo(v.id(req.params.id, 'complaint id'));
  res.setHeader('Content-Type', p.photo_mime);
  res.setHeader('Cache-Control', 'private, max-age=86400');
  res.send(p.photo);
}));

// Body: { action: 'resolve' | 'reject', refund?: rupees, note?: text (required to reject) }
router.post('/complaints/:id/resolve', ah(async (req, res) => {
  res.json(await complaints.resolveComplaint(req.user.id, req.params.id, req.body));
}));

// ---------- Cash on delivery ----------
// Cash each rider collected on a date, stop by stop, so it can be checked when they hand it in.
router.get('/cash', ah(async (req, res) => {
  const date = v.date(req.query.date, 'date') || time.istDate();
  const { rows: stops } = await db.query(
    `SELECT d.id AS delivery_id, d.rider_id, r.name AS rider_name, d.customer_id, u.name AS customer_name, c.address,
       d.amount, d.cash_collected, d.event_at, d.status, c.payment_mode, c.wallet_balance
     FROM deliveries d JOIN users u ON u.id = d.customer_id JOIN customers c ON c.user_id = d.customer_id
     LEFT JOIN users r ON r.id = d.rider_id
     WHERE d.delivery_date = $1 AND (d.cash_collected > 0 OR c.payment_mode = 'cod') AND d.status <> 'skipped'
     ORDER BY d.rider_id, d.route_order, d.id`, [date],
  );
  const byRider = {};
  for (const s of stops) {
    const k = s.rider_id ?? 0;
    const r = (byRider[k] ||= { rider_id: s.rider_id, rider_name: s.rider_name || 'Unassigned', collected: 0, stops: 0, cod_stops: 0 });
    r.collected += s.cash_collected;
    if (s.cash_collected > 0) r.stops += 1;
    if (s.payment_mode === 'cod') r.cod_stops += 1;
  }
  const riders = Object.values(byRider);
  const { rows: [due] } = await db.query(
    `SELECT COUNT(*)::int AS customers, COALESCE(SUM(-wallet_balance), 0)::bigint AS amount
     FROM customers WHERE payment_mode = 'cod' AND wallet_balance < 0`,
  );
  res.json({ date, total: riders.reduce((m, r) => m + r.collected, 0), riders, stops, outstanding: due });
}));

// ---------- Demand sheet ----------
router.get('/demand', ah(async (req, res) => {
  const date = v.date(req.query.date, 'date') || time.addDays(time.istDate(), 1);
  if (req.query.format != null && !['csv', 'json'].includes(req.query.format)) throw badRequest('format must be csv or json');
  const demand = await demandFor(date);
  if (req.query.format === 'csv') {
    // Quote and escape text, and stop a name like "=cmd()" running as a formula in Excel.
    const cell = (x) => `"${String(x).replace(/"/g, '""').replace(/^([=+\-@])/, "'$1")}"`;
    const lines = ['product,unit,quantity,customers', ...demand.products.map((p) => `${cell(p.name)},${cell(p.unit)},${p.quantity},${p.customers}`)];
    res.setHeader('Content-Type', 'text/csv');
    res.setHeader('Content-Disposition', `attachment; filename="demand-${date}.csv"`);
    return res.send(lines.join('\n'));
  }
  return res.json(demand);
}));

// ---------- Riders and routes ----------
router.get('/riders', ah(async (_req, res) => {
  const { rows } = await db.query(
    `SELECT u.id, u.name, u.phone,
       COALESCE(json_agg(json_build_object('id', cu.id, 'name', cu.name, 'address', c.address, 'route_order', c.route_order)
         ORDER BY c.route_order) FILTER (WHERE c.user_id IS NOT NULL), '[]') AS customers
     FROM users u LEFT JOIN customers c ON c.rider_id = u.id LEFT JOIN users cu ON cu.id = c.user_id
     WHERE u.role = 'rider' GROUP BY u.id ORDER BY u.id`,
  );
  res.json(rows);
}));

router.post('/riders', ah(async (req, res) => {
  const name = v.str(req.body.name, 'name', { min: 2, max: 60 });
  const phone = v.phone(req.body.phone);
  const { rows: [r] } = await db.query(
    `INSERT INTO users (phone, name, role) VALUES ($1, $2, 'rider') ON CONFLICT (phone) DO NOTHING RETURNING id, name, phone`,
    [phone, name],
  );
  if (!r) throw conflict('duplicate', 'That phone number is already registered to another account');
  res.status(201).json(r);
}));

// Assign customers to a rider's route, in order. Body: { customer_ids: [ordered ids] }
// Takes effect from the next order lock; today's locked route is unchanged.
router.put('/riders/:id/route', ah(async (req, res) => {
  const riderId = v.id(req.params.id, 'rider id');
  const ids = v.idList(req.body.customer_ids, 'customer_ids', { max: 500 });
  const { rows: [rider] } = await db.query(`SELECT id FROM users WHERE id = $1 AND role = 'rider'`, [riderId]);
  if (!rider) throw notFound('Rider not found');
  const { rows: known } = await db.query('SELECT user_id FROM customers WHERE user_id = ANY($1::int[])', [ids]);
  if (known.length !== ids.length) {
    const ok = new Set(known.map((k) => k.user_id));
    throw badRequest('Some ids are not customers', { unknown: ids.filter((i) => !ok.has(i)) });
  }
  await db.withTransaction(async (client) => {
    // Customers taken off this route become unassigned until put on another.
    await client.query('UPDATE customers SET rider_id = NULL WHERE rider_id = $1 AND NOT (user_id = ANY($2::int[]))', [riderId, ids]);
    for (let i = 0; i < ids.length; i += 1) {
      await client.query('UPDATE customers SET rider_id = $1, route_order = $2 WHERE user_id = $3', [riderId, i + 1, ids[i]]);
    }
  });
  res.json({ ok: true, note: 'Applies from the next locked day.' });
}));

// ---------- Today's delivery status ----------
router.get('/status', ah(async (req, res) => {
  const now = new Date();
  const date = v.date(req.query.date, 'date') || time.istDate(now);
  const s = await ensureDayState(date, now);
  const { rows } = await db.query(
    `SELECT u.id AS rider_id, u.name AS rider_name,
       COUNT(*) FILTER (WHERE d.status = 'delivered')::int AS delivered,
       COUNT(*) FILTER (WHERE d.status = 'pending')::int AS pending,
       COUNT(*) FILTER (WHERE d.status = 'not_delivered')::int AS not_delivered,
       COUNT(*) FILTER (WHERE d.status = 'skipped')::int AS skipped,
       MAX(d.event_at) AS last_update
     FROM deliveries d LEFT JOIN users u ON u.id = d.rider_id
     WHERE d.delivery_date = $1 GROUP BY u.id ORDER BY u.id`, [date],
  );
  const { rows: stops } = await db.query(
    `SELECT d.id, d.rider_id, d.route_order, d.status, d.reason, d.event_at, d.proof_photo_url, d.proof_lat, d.proof_lng,
       u.name AS customer_name, c.address
     FROM deliveries d JOIN users u ON u.id = d.customer_id JOIN customers c ON c.user_id = d.customer_id
     WHERE d.delivery_date = $1 AND d.status <> 'skipped' ORDER BY d.rider_id, d.route_order`, [date],
  );
  res.json({ date, serverTime: now.toISOString(), lockoutAt: time.lockoutInstant(date, s.riderLockout).toISOString(), routes: rows, stops });
}));

// ---------- Settings ----------
router.get('/settings', ah(async (_req, res) => res.json(await getSettings())));

router.put('/settings', ah(async (req, res) => {
  const { orderCutoff, riderLockout, lowBalanceDays } = req.body;
  if (orderCutoff == null && riderLockout == null && lowBalanceDays == null) {
    throw badRequest('Send orderCutoff, riderLockout or lowBalanceDays');
  }
  // Validate everything first, so a bad value can't leave half the settings saved.
  if (orderCutoff != null && !time.isValidHHMM(orderCutoff)) throw badRequest('orderCutoff must be HH:MM (24h, IST)');
  if (riderLockout != null && !time.isValidHHMM(riderLockout)) throw badRequest('riderLockout must be HH:MM (24h, IST)');
  if (lowBalanceDays != null && (!Number.isInteger(lowBalanceDays) || lowBalanceDays < 1 || lowBalanceDays > 30)) {
    throw badRequest('lowBalanceDays must be a whole number from 1 to 30');
  }
  // Riders work the morning of the delivery day, after the previous evening's cutoff.
  const cur = await getSettings();
  const cutoff = orderCutoff ?? cur.orderCutoff;
  const lockout = riderLockout ?? cur.riderLockout;
  if (lockout >= cutoff) throw badRequest(`The rider lockout (${lockout}) must be earlier in the day than the order cutoff (${cutoff})`);
  if (cutoff < '12:00') throw badRequest('The order cutoff is the evening before delivery, so it must be 12:00 or later');
  if (orderCutoff != null) {
    if (!time.isValidHHMM(orderCutoff)) throw badRequest('orderCutoff must be HH:MM (24h, IST)');
    await updateSetting('order_cutoff', orderCutoff);
  }
  if (riderLockout != null) {
    if (!time.isValidHHMM(riderLockout)) throw badRequest('riderLockout must be HH:MM (24h, IST)');
    await updateSetting('rider_lockout', riderLockout);
  }
  if (lowBalanceDays != null) {
    if (!Number.isInteger(lowBalanceDays) || lowBalanceDays < 1) throw badRequest('lowBalanceDays must be a whole number of days');
    await updateSetting('low_balance_days', lowBalanceDays);
  }
  res.json(await getSettings());
}));

// ---------- Offers ----------
function parseOffer(b, existing = {}) {
  const o = { ...existing, ...b };
  o.name = v.str(o.name, 'name', { min: 3, max: 80 });
  o.description = v.str(o.description ?? '', 'description', { max: 300, required: false }) ?? '';
  if (o.is_percent && Number(o.value) > 100) throw badRequest('A percent offer can be at most 100');
  if (Number(o.value) > 10000000) throw badRequest('value is too large');
  if (Number(o.usage_limit) > 1000) throw badRequest('usage_limit can be at most 1000 per customer');
  if (o.min_amount != null && (!Number.isInteger(Number(o.min_amount)) || Number(o.min_amount) < 0)) throw badRequest('min_amount must be paise, 0 or more');
  if (o.starts_at instanceof Date) o.starts_at = time.istDate(o.starts_at);
  if (o.ends_at instanceof Date) o.ends_at = time.istDate(o.ends_at);
  if (!['intro_price', 'recharge_bonus'].includes(o.type)) throw badRequest('type must be intro_price or recharge_bonus');
  if (!time.isValidDate(o.starts_at)) throw badRequest('starts_at must be YYYY-MM-DD');
  if (o.ends_at && !time.isValidDate(o.ends_at)) throw badRequest('ends_at must be YYYY-MM-DD');
  if (o.ends_at && o.ends_at < o.starts_at) throw badRequest('ends_at is before starts_at');
  if (!Number.isInteger(Number(o.value)) || Number(o.value) < 0) throw badRequest('value must be paise (or a percent)');
  if (!Number.isInteger(Number(o.usage_limit)) || Number(o.usage_limit) < 1) throw badRequest('usage_limit must be at least 1');
  if (!['all', 'new_customers'].includes(o.eligibility || 'all')) throw badRequest('eligibility must be all or new_customers');
  return [o.name, o.description || '', o.type, Number(o.value), Boolean(o.is_percent), Number(o.min_amount || 0),
    o.category || null, o.eligibility || 'all', Number(o.usage_limit), o.starts_at, o.ends_at || null, o.is_active !== false];
}

const OFFER_COLS = 'name, description, type, value, is_percent, min_amount, category, eligibility, usage_limit, starts_at, ends_at, is_active';

// List with usage stats: how many customers used each offer and total discount given.
router.get('/offers', ah(async (_req, res) => {
  const { rows } = await db.query(
    `SELECT o.*, COUNT(DISTINCT r.customer_id)::int AS customers_used, COUNT(r.id)::int AS redemptions,
       COALESCE(SUM(r.discount), 0)::bigint AS total_discount
     FROM offers o LEFT JOIN offer_redemptions r ON r.offer_id = o.id GROUP BY o.id ORDER BY o.id`,
  );
  res.json(rows);
}));

router.post('/offers', ah(async (req, res) => {
  const { rows: [o] } = await db.query(
    `INSERT INTO offers (${OFFER_COLS}) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12) RETURNING *`, parseOffer(req.body),
  );
  res.status(201).json(o);
}));

// Edit, reschedule or switch off ({ is_active: false }).
router.patch('/offers/:id', ah(async (req, res) => {
  const { rows: [existing] } = await db.query('SELECT * FROM offers WHERE id = $1', [v.id(req.params.id, 'offer id')]);
  if (!existing) throw notFound('Offer not found');
  const { rows: [o] } = await db.query(
    `UPDATE offers SET (${OFFER_COLS}) = ($2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13) WHERE id = $1 RETURNING *`,
    [existing.id, ...parseOffer(req.body, existing)],
  );
  res.json(o);
}));

// ---------- Reports ----------
router.get('/reports/daily', ah(async (req, res) => {
  const to = v.date(req.query.to, 'to') || time.istDate();
  const from = v.date(req.query.from, 'from') || time.addDays(to, -6);
  if (from > to) throw badRequest('from must not be after to');
  if (time.daysBetween(from, to) > 366) throw badRequest('A report can cover at most a year');
  const { rows } = await db.query(
    `SELECT delivery_date AS date,
       COALESCE(SUM(amount) FILTER (WHERE status = 'delivered'), 0)::bigint AS revenue,
       COALESCE(SUM(discount) FILTER (WHERE status = 'delivered'), 0)::bigint AS discounts,
       COUNT(*) FILTER (WHERE status = 'delivered')::int AS delivered,
       COUNT(*) FILTER (WHERE status = 'not_delivered')::int AS not_delivered,
       ROUND(100.0 * COUNT(*) FILTER (WHERE status = 'not_delivered')
         / NULLIF(COUNT(*) FILTER (WHERE status IN ('delivered', 'not_delivered')), 0), 1) AS not_delivered_rate
     FROM deliveries WHERE delivery_date BETWEEN $1 AND $2 GROUP BY delivery_date ORDER BY delivery_date`, [from, to],
  );
  res.json(rows);
}));

module.exports = router;
