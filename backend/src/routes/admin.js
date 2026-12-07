// Admin panel API.
const express = require('express');
const db = require('../db');
const time = require('../lib/time');
const { ah, badRequest, notFound } = require('../lib/errors');
const { requireAuth } = require('../middleware/auth');
const { getSettings, updateSetting } = require('../services/settings');
const { ensureDayState, demandFor } = require('../services/orders');
const { applyWalletTx } = require('../services/wallet');
const { notify } = require('../services/notify');

const router = express.Router();
router.use(requireAuth('admin'));

const rupeesToPaise = (v, name) => {
  const n = Math.round(Number(v) * 100);
  if (!Number.isFinite(n) || n < 0) throw badRequest(`${name} must be a positive amount in rupees`);
  return n;
};

// ---------- Products ----------
router.get('/products', ah(async (_req, res) => {
  const { rows } = await db.query('SELECT * FROM products ORDER BY id');
  res.json(rows);
}));

router.post('/products', ah(async (req, res) => {
  const { name, unit, category = 'milk', is_active: active = true } = req.body;
  if (!name || !unit) throw badRequest('name and unit are required');
  const price = rupeesToPaise(req.body.price, 'price');
  const { rows: [p] } = await db.query(
    'INSERT INTO products (name, unit, price, category, is_active) VALUES ($1, $2, $3, $4, $5) RETURNING *',
    [name, unit, price, category, Boolean(active)],
  );
  res.status(201).json(p);
}));

// Price changes apply to orders locked after the change; locked orders keep their price.
router.patch('/products/:id', ah(async (req, res) => {
  const { name, unit, category, is_active: active } = req.body;
  const price = req.body.price != null ? rupeesToPaise(req.body.price, 'price') : null;
  const { rows: [p] } = await db.query(
    `UPDATE products SET name = COALESCE($2, name), unit = COALESCE($3, unit), price = COALESCE($4, price),
       category = COALESCE($5, category), is_active = COALESCE($6, is_active) WHERE id = $1 RETURNING *`,
    [req.params.id, name ?? null, unit ?? null, price, category ?? null, active ?? null],
  );
  if (!p) throw notFound('Product not found');
  res.json(p);
}));

// ---------- Customers ----------
router.get('/customers', ah(async (_req, res) => {
  const today = time.istDate();
  const { rows } = await db.query(
    `SELECT u.id, u.name, u.phone, c.address, c.wallet_balance, c.rider_id, r.name AS rider_name, c.route_order,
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

router.get('/customers/:id/wallet', ah(async (req, res) => {
  const { rows } = await db.query(
    'SELECT * FROM wallet_transactions WHERE customer_id = $1 ORDER BY created_at DESC, id DESC LIMIT 200', [req.params.id],
  );
  res.json(rows);
}));

// Manual credit or debit. A reason is required and stored on the ledger line.
// The app sends a request_id so a double-click can't apply it twice.
router.post('/customers/:id/wallet', ah(async (req, res) => {
  const customerId = Number(req.params.id);
  const { type, reason, request_id: requestId } = req.body;
  if (!['credit', 'debit'].includes(type)) throw badRequest('type must be credit or debit');
  if (!reason || String(reason).trim().length < 3) throw badRequest('A reason is required');
  if (!requestId) throw badRequest('request_id is required (any unique string per click)');
  const amount = rupeesToPaise(req.body.amount, 'amount');
  if (amount === 0) throw badRequest('amount must be more than zero');

  const result = await db.withTransaction(async (client) => {
    const r = await applyWalletTx(client, {
      customerId,
      amount: type === 'credit' ? amount : -amount,
      type: type === 'credit' ? 'admin_credit' : 'admin_debit',
      description: `${type === 'credit' ? 'Credit' : 'Debit'} by admin: ${String(reason).trim()}`,
      key: `admin:${req.user.id}:${requestId}`,
      meta: { admin_id: req.user.id, reason },
    });
    if (r.applied) {
      await notify(client, customerId, type === 'credit' ? 'Wallet credited' : 'Wallet debited',
        `₹${(amount / 100).toFixed(2)} ${type === 'credit' ? 'added to' : 'deducted from'} your wallet: ${reason}`);
    }
    return r;
  });
  res.json({ applied: result.applied, transaction: result.tx });
}));

// ---------- Demand sheet ----------
router.get('/demand', ah(async (req, res) => {
  const date = req.query.date || time.addDays(time.istDate(), 1);
  if (!time.isValidDate(date)) throw badRequest('date must be YYYY-MM-DD');
  const demand = await demandFor(date);
  if (req.query.format === 'csv') {
    const lines = ['product,unit,quantity,customers', ...demand.products.map((p) => `"${p.name}","${p.unit}",${p.quantity},${p.customers}`)];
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
  const phone = String(req.body.phone || '').replace(/\D/g, '').slice(-10);
  if (phone.length !== 10 || !req.body.name) throw badRequest('name and a 10 digit phone are required');
  const { rows: [r] } = await db.query(
    `INSERT INTO users (phone, name, role) VALUES ($1, $2, 'rider') ON CONFLICT (phone) DO NOTHING RETURNING id, name, phone`,
    [phone, req.body.name],
  );
  if (!r) throw badRequest('That phone number is already registered');
  res.status(201).json(r);
}));

// Assign customers to a rider's route, in order. Body: { customer_ids: [ordered ids] }
// Takes effect from the next order lock; today's locked route is unchanged.
router.put('/riders/:id/route', ah(async (req, res) => {
  const riderId = Number(req.params.id);
  const ids = req.body.customer_ids;
  if (!Array.isArray(ids) || !ids.every(Number.isInteger)) throw badRequest('customer_ids must be an array of ids');
  const { rows: [rider] } = await db.query(`SELECT id FROM users WHERE id = $1 AND role = 'rider'`, [riderId]);
  if (!rider) throw notFound('Rider not found');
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
  const date = req.query.date || time.istDate(now);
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
  if (!o.name) throw badRequest('name is required');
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
  const { rows: [existing] } = await db.query('SELECT * FROM offers WHERE id = $1', [req.params.id]);
  if (!existing) throw notFound('Offer not found');
  const { rows: [o] } = await db.query(
    `UPDATE offers SET (${OFFER_COLS}) = ($2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13) WHERE id = $1 RETURNING *`,
    [existing.id, ...parseOffer(req.body, existing)],
  );
  res.json(o);
}));

// ---------- Reports ----------
router.get('/reports/daily', ah(async (req, res) => {
  const to = req.query.to || time.istDate();
  const from = req.query.from || time.addDays(to, -6);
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
