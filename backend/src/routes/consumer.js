// Consumer app API. Every route acts on the signed-in customer only.
const express = require('express');
const db = require('../db');
const time = require('../lib/time');
const { ah, badRequest, notFound, conflict } = require('../lib/errors');
const { requireAuth } = require('../middleware/auth');
const { getSettings } = require('../services/settings');
const { ensureDayState, loadOrderInputs, computeOrders } = require('../services/orders');
const { loadCustomerPlan, plannedOrder, walletHealth } = require('../services/customer');
const { streakFor, badgesFor } = require('../services/rewards');
const { isOfferLive } = require('../lib/offers');
const v = require('../lib/validate');
const complaints = require('../services/complaints');

const router = express.Router();
router.use(requireAuth('consumer'));

/**
 * The cutoff rule in one place. Given the date the customer asked for, return
 * the date the change will really apply from and, if it moved, a notice the
 * app shows as is.
 */
async function effectiveDate(requested) {
  const s = await getSettings();
  const now = new Date();
  const earliest = time.earliestEditableDate(now, s.orderCutoff);
  const date = requested && requested > earliest ? requested : earliest;
  const moved = Boolean(requested) && requested < earliest;
  const afterCutoff = earliest !== time.addDays(time.istDate(now), 1);
  let notice = null;
  if (moved || (!requested && afterCutoff)) {
    notice = `It's past the ${s.orderCutoff} IST cutoff, so tomorrow's order is already locked. `
      + `This change applies from ${date}.`;
  }
  return { date, earliest, notice, cutoff: s.orderCutoff };
}

// Limits that keep a typo from becoming a 1,000-packet order or a delivery booked for 2099.
const MAX_QTY = 20;
const PLAN_AHEAD_DAYS = 365;
const MAX_VACATION_DAYS = 90;
const asInt = (val, name) => (name === 'quantity' ? v.int(val, name, { min: 1, max: MAX_QTY }) : v.id(val, name));
const optDate = (val, name) => v.notTooFar(v.date(val, name), name, PLAN_AHEAD_DAYS);

// ---------- Profile ----------
router.get('/profile', ah(async (req, res) => {
  const { rows: [p] } = await db.query(
    `SELECT u.id, u.name, u.phone, c.address, c.lat, c.lng, c.delivery_instructions, c.wallet_balance
     FROM users u JOIN customers c ON c.user_id = u.id WHERE u.id = $1`, [req.user.id],
  );
  res.json(p);
}));

router.put('/profile', ah(async (req, res) => {
  const b = req.body || {};
  if (!['name', 'address', 'lat', 'lng', 'delivery_instructions'].some((k) => b[k] !== undefined)) {
    throw badRequest('Nothing to update: send name, address, lat/lng or delivery_instructions');
  }
  const name = b.name !== undefined ? v.str(b.name, 'name', { min: 2, max: 60 }) : null;
  const address = b.address !== undefined ? v.str(b.address, 'address', { min: 5, max: 300 }) : null;
  const instr = b.delivery_instructions !== undefined ? (v.str(b.delivery_instructions, 'delivery_instructions', { max: 200, required: false }) ?? '') : null;
  const [lat, lng] = v.latLng(b.lat ?? null, b.lng ?? null);
  await db.withTransaction(async (client) => {
    if (name != null) await client.query('UPDATE users SET name = $2 WHERE id = $1', [req.user.id, name]);
    await client.query(
      `UPDATE customers SET address = COALESCE($2, address), lat = COALESCE($3, lat), lng = COALESCE($4, lng),
         delivery_instructions = COALESCE($5, delivery_instructions) WHERE user_id = $1`,
      [req.user.id, address, lat, lng, instr],
    );
  });
  res.json({ ok: true });
}));

// ---------- Catalogue ----------
router.get('/products', ah(async (_req, res) => {
  const { rows } = await db.query('SELECT id, name, unit, price, category FROM products WHERE is_active ORDER BY id');
  res.json(rows);
}));

// ---------- Home ----------
router.get('/home', ah(async (req, res) => {
  const now = new Date();
  const today = time.istDate(now);
  const tomorrow = time.addDays(today, 1);
  const s = await ensureDayState(tomorrow, now);
  const locked = time.isOrderLocked(tomorrow, now, s.orderCutoff);

  let tomorrowOrder;
  if (locked) {
    const { rows: [d] } = await db.query(
      'SELECT id, status, reason, amount, discount FROM deliveries WHERE customer_id = $1 AND delivery_date = $2',
      [req.user.id, tomorrow],
    );
    const items = d ? (await db.query(
      `SELECT di.product_id, p.name, p.unit, di.quantity, di.unit_price, di.source
       FROM delivery_items di JOIN products p ON p.id = di.product_id WHERE di.delivery_id = $1`, [d.id],
    )).rows : [];
    tomorrowOrder = { date: tomorrow, locked: true, status: d ? d.status : 'none', reason: d && d.reason, items, total: d ? d.amount : 0, discount: d ? d.discount : 0 };
  } else {
    // Same computation the lock will use, including offers, so the saving shown now is what they'll pay.
    const o = computeOrders(await loadOrderInputs(db, tomorrow), tomorrow).find((x) => x.customer.user_id === req.user.id);
    tomorrowOrder = o
      ? { date: tomorrow, locked: false, status: o.skipped ? 'skipped' : 'planned', items: o.items, total: o.price.net, discount: o.price.discount, offer: o.price.offer && o.price.offer.name }
      : { date: tomorrow, locked: false, status: 'none', items: [], total: 0, discount: 0 };
  }

  const [wallet, streak, badges, unread] = await Promise.all([
    walletHealth(req.user.id),
    streakFor(db, req.user.id),
    badgesFor(db, req.user.id),
    db.query('SELECT COUNT(*)::int AS n FROM notifications WHERE user_id = $1 AND NOT is_read', [req.user.id]),
  ]);
  res.json({
    serverTime: now.toISOString(),
    today,
    cutoff: {
      time: s.orderCutoff,
      tomorrowLocked: locked,
      message: locked
        ? `Tomorrow's order is locked (cutoff ${s.orderCutoff} IST). Changes now apply from ${time.addDays(today, 2)}.`
        : `You can change tomorrow's order until ${s.orderCutoff} IST tonight.`,
    },
    tomorrow: tomorrowOrder,
    wallet,
    streak,
    badges,
    unreadNotifications: unread.rows[0].n,
  });
}));

// ---------- Subscriptions ----------
router.get('/subscriptions', ah(async (req, res) => {
  const today = time.istDate();
  const { rows } = await db.query(
    `SELECT s.*, p.name AS product_name, p.unit, p.price FROM subscriptions s JOIN products p ON p.id = s.product_id
     WHERE s.customer_id = $1 AND (s.end_date IS NULL OR s.end_date >= $2) ORDER BY s.id`, [req.user.id, today],
  );
  res.json(rows);
}));

function parseFrequency(body) {
  const { frequency } = body;
  if (!['daily', 'alternate', 'weekdays'].includes(frequency)) throw badRequest('frequency must be daily, alternate or weekdays');
  let weekdays = [];
  if (frequency === 'weekdays') {
    if (!Array.isArray(body.weekdays) || !body.weekdays.length) throw badRequest('Pick at least one weekday (0 = Sunday ... 6 = Saturday)');
    if (!body.weekdays.every((d) => Number.isInteger(d) && d >= 0 && d <= 6)) throw badRequest('weekdays must be numbers from 0 (Sunday) to 6 (Saturday)');
    weekdays = [...new Set(body.weekdays)].sort();
  }
  return { frequency, weekdays };
}

router.post('/subscriptions', ah(async (req, res) => {
  const productId = asInt(req.body.product_id, 'product_id');
  const quantity = asInt(req.body.quantity, 'quantity');
  const { frequency, weekdays } = parseFrequency(req.body);
  const eff = await effectiveDate(optDate(req.body.start_date, 'start_date'));
  const { rows: [p] } = await db.query('SELECT id FROM products WHERE id = $1 AND is_active', [productId]);
  if (!p) throw badRequest('Product not available');
  const { rows: [sub] } = await db.query(
    `INSERT INTO subscriptions (customer_id, product_id, quantity, frequency, weekdays, start_date)
     VALUES ($1, $2, $3, $4, $5, $6) RETURNING *`,
    [req.user.id, productId, quantity, frequency, weekdays, eff.date],
  );
  res.status(201).json({ subscription: sub, appliesFrom: eff.date, notice: eff.notice });
}));

async function ownSubscription(customerId, rawId) {
  const id = v.id(rawId, 'subscription id');
  const { rows: [sub] } = await db.query('SELECT * FROM subscriptions WHERE id = $1 AND customer_id = $2', [id, customerId]);
  if (!sub) throw notFound('Subscription not found');
  return sub;
}

// Change quantity (and optionally frequency) from a date.
// Old row ends the day before; a new row starts on the effective date.
router.patch('/subscriptions/:id', ah(async (req, res) => {
  const sub = await ownSubscription(req.user.id, Number(req.params.id));
  const quantity = req.body.quantity != null ? asInt(req.body.quantity, 'quantity') : sub.quantity;
  const freq = req.body.frequency ? parseFrequency(req.body) : { frequency: sub.frequency, weekdays: sub.weekdays };
  const eff = await effectiveDate(optDate(req.body.effective_from, 'effective_from'));
  if (sub.end_date && sub.end_date < eff.date) throw badRequest('This subscription has ended');

  const updated = await db.withTransaction(async (client) => {
    if (sub.start_date >= eff.date) {
      // Hasn't started yet: edit in place.
      const { rows: [s] } = await client.query(
        'UPDATE subscriptions SET quantity = $2, frequency = $3, weekdays = $4 WHERE id = $1 RETURNING *',
        [sub.id, quantity, freq.frequency, freq.weekdays],
      );
      return s;
    }
    await client.query('UPDATE subscriptions SET end_date = $2 WHERE id = $1', [sub.id, time.addDays(eff.date, -1)]);
    const { rows: [s] } = await client.query(
      `INSERT INTO subscriptions (customer_id, product_id, quantity, frequency, weekdays, start_date, end_date)
       VALUES ($1, $2, $3, $4, $5, $6, $7) RETURNING *`,
      [sub.customer_id, sub.product_id, quantity, freq.frequency, freq.weekdays, eff.date, sub.end_date],
    );
    // Keep vacation/skip rows that targeted the old subscription working for the new one.
    await client.query('UPDATE pauses SET subscription_id = $2 WHERE subscription_id = $1 AND to_date >= $3', [sub.id, s.id, eff.date]);
    return s;
  });
  res.json({ subscription: updated, appliesFrom: eff.date, notice: eff.notice });
}));

router.delete('/subscriptions/:id', ah(async (req, res) => {
  const sub = await ownSubscription(req.user.id, Number(req.params.id));
  const eff = await effectiveDate(null);
  const endDate = time.addDays(eff.date, -1);
  if (sub.start_date > endDate) await db.query('DELETE FROM subscriptions WHERE id = $1', [sub.id]);
  else await db.query('UPDATE subscriptions SET end_date = LEAST(COALESCE(end_date, $2), $2) WHERE id = $1', [sub.id, endDate]);
  res.json({ ok: true, lastDelivery: sub.start_date > endDate ? null : endDate, notice: eff.notice });
}));

// ---------- Skip and vacation ----------

// Skip one date (default: tomorrow). After the cutoff we do NOT silently move
// the skip to another day: we refuse and tell the customer which day they can skip.
router.post('/skip', ah(async (req, res) => {
  const s = await getSettings();
  const now = new Date();
  const date = optDate(req.body.date, 'date') || time.addDays(time.istDate(now), 1);
  const earliest = time.earliestEditableDate(now, s.orderCutoff);
  if (date < earliest) {
    throw conflict('cutoff_passed',
      `Tomorrow's order locked at ${s.orderCutoff} IST and is already packed. You can skip ${earliest} or later.`,
      { earliestSkippable: earliest });
  }
  const subId = req.body.subscription_id != null ? v.id(req.body.subscription_id, 'subscription_id') : null;
  if (subId) await ownSubscription(req.user.id, subId);
  // Tapping Skip twice (or a retry after a timeout) must not add a second skip.
  const { rows: [already] } = await db.query(
    `SELECT * FROM pauses WHERE customer_id = $1 AND from_date <= $2 AND to_date >= $2
       AND (subscription_id IS NULL OR subscription_id IS NOT DISTINCT FROM $3) ORDER BY subscription_id NULLS FIRST LIMIT 1`,
    [req.user.id, date, subId],
  );
  if (already) return res.json({ pause: already, alreadySkipped: true, message: `${date} is already skipped. You won't be charged for it.` });
  const { rows: [p] } = await db.query(
    `INSERT INTO pauses (customer_id, subscription_id, from_date, to_date, kind) VALUES ($1, $2, $3, $3, 'skip') RETURNING *`,
    [req.user.id, subId, date],
  );
  return res.status(201).json({ pause: p, message: `Skipped ${date}. You won't be charged for it.` });
}));

router.post('/pauses', ah(async (req, res) => {
  const from = optDate(req.body.from_date, 'from_date');
  const to = optDate(req.body.to_date, 'to_date');
  if (!from || !to || to < from) throw badRequest('from_date and to_date are required, and to_date must not be before from_date');
  const eff = await effectiveDate(from);
  if (to < eff.date) throw conflict('cutoff_passed', `Those dates are already locked. The earliest you can pause is ${eff.earliest}.`, { earliest: eff.earliest });
  if (time.daysBetween(eff.date, to) + 1 > MAX_VACATION_DAYS) {
    throw badRequest(`A vacation can be at most ${MAX_VACATION_DAYS} days. For longer breaks, cancel the plan and start a new one when you're back.`);
  }
  const subId = req.body.subscription_id != null ? v.id(req.body.subscription_id, 'subscription_id') : null;
  if (subId) await ownSubscription(req.user.id, subId);
  const { rows: [overlap] } = await db.query(
    `SELECT from_date, to_date FROM pauses WHERE customer_id = $1 AND kind = 'vacation' AND from_date <= $3 AND to_date >= $2
       AND (subscription_id IS NULL OR $4::int IS NULL OR subscription_id = $4) LIMIT 1`,
    [req.user.id, eff.date, to, subId],
  );
  if (overlap) {
    throw conflict('overlap', `You already have a vacation from ${overlap.from_date} to ${overlap.to_date}. Change that one instead.`, overlap);
  }
  const { rows: [p] } = await db.query(
    `INSERT INTO pauses (customer_id, subscription_id, from_date, to_date, kind) VALUES ($1, $2, $3, $4, 'vacation') RETURNING *`,
    [req.user.id, subId, eff.date, to],
  );
  res.status(201).json({ pause: p, appliesFrom: eff.date, notice: eff.notice });
}));

router.get('/pauses', ah(async (req, res) => {
  const { rows } = await db.query(
    'SELECT * FROM pauses WHERE customer_id = $1 AND to_date >= $2 ORDER BY from_date', [req.user.id, time.istDate()],
  );
  res.json(rows);
}));

// Cancel a skip/vacation. Locked days stay as they are; the rest is removed.
router.delete('/pauses/:id', ah(async (req, res) => {
  const { rows: [p] } = await db.query('SELECT * FROM pauses WHERE id = $1 AND customer_id = $2', [v.id(req.params.id), req.user.id]);
  if (!p) throw notFound('Pause not found');
  const eff = await effectiveDate(null);
  if (p.to_date < eff.date) throw conflict('cutoff_passed', 'These dates are already locked and cannot be changed.');
  if (p.from_date >= eff.date) await db.query('DELETE FROM pauses WHERE id = $1', [p.id]);
  else await db.query('UPDATE pauses SET to_date = $2 WHERE id = $1', [p.id, time.addDays(eff.date, -1)]);
  res.json({ ok: true, resumesFrom: eff.date, notice: eff.notice });
}));

// ---------- One-time add-ons ----------
router.post('/addons', ah(async (req, res) => {
  const s = await getSettings();
  const now = new Date();
  const date = optDate(req.body.date, 'date') || time.addDays(time.istDate(now), 1);
  const earliest = time.earliestEditableDate(now, s.orderCutoff);
  if (date < earliest) {
    throw conflict('cutoff_passed', `Tomorrow's order locked at ${s.orderCutoff} IST. You can add extras for ${earliest} or later.`, { earliest });
  }
  const productId = asInt(req.body.product_id, 'product_id');
  const quantity = asInt(req.body.quantity, 'quantity');
  const { rows: [prod] } = await db.query('SELECT * FROM products WHERE id = $1 AND is_active', [productId]);
  if (!prod) throw badRequest('Product not available');
  const { rows: [a] } = await db.query(
    'INSERT INTO addons (customer_id, product_id, quantity, delivery_date) VALUES ($1, $2, $3, $4) RETURNING *',
    [req.user.id, productId, quantity, date],
  );
  res.status(201).json({ addon: a, message: `${quantity} × ${prod.name} added for ${date}.` });
}));

router.get('/addons', ah(async (req, res) => {
  const { rows } = await db.query(
    `SELECT a.*, p.name, p.unit, p.price FROM addons a JOIN products p ON p.id = a.product_id
     WHERE a.customer_id = $1 AND a.delivery_date > $2 ORDER BY a.delivery_date`, [req.user.id, time.istDate()],
  );
  res.json(rows);
}));

router.delete('/addons/:id', ah(async (req, res) => {
  const { rows: [a] } = await db.query('SELECT * FROM addons WHERE id = $1 AND customer_id = $2', [v.id(req.params.id), req.user.id]);
  if (!a) throw notFound('Add-on not found');
  const s = await getSettings();
  if (a.delivery_date < time.earliestEditableDate(new Date(), s.orderCutoff)) throw conflict('cutoff_passed', 'This order is already locked.');
  await db.query('DELETE FROM addons WHERE id = $1', [a.id]);
  res.json({ ok: true });
}));

// ---------- Wallet ----------
router.get('/wallet', ah(async (req, res) => {
  const [health, tx] = await Promise.all([
    walletHealth(req.user.id),
    db.query(
      `SELECT id, amount, type, description, balance_after, meta, created_at FROM wallet_transactions
       WHERE customer_id = $1 ORDER BY created_at DESC, id DESC LIMIT 200`, [req.user.id],
    ),
  ]);
  res.json({ ...health, transactions: tx.rows });
}));

// Monthly statement: opening/closing balance and totals by type.
router.get('/statement', ah(async (req, res) => {
  const month = v.month(req.query.month);
  const start = time.istInstant(`${month}-01`);
  const [y, m] = month.split('-').map(Number);
  const nextMonth = m === 12 ? `${y + 1}-01-01` : `${y}-${String(m + 1).padStart(2, '0')}-01`;
  const end = time.istInstant(nextMonth);
  const { rows } = await db.query(
    `SELECT id, amount, type, description, balance_after, meta, created_at FROM wallet_transactions
     WHERE customer_id = $1 AND created_at >= $2 AND created_at < $3 ORDER BY created_at, id`, [req.user.id, start, end],
  );
  const totals = {};
  for (const r of rows) totals[r.type] = (totals[r.type] || 0) + r.amount;
  const closing = rows.length ? rows[rows.length - 1].balance_after : null;
  const opening = rows.length ? rows[0].balance_after - rows[0].amount : null;
  const { rows: [del] } = await db.query(
    `SELECT COUNT(*) FILTER (WHERE status = 'delivered')::int AS delivered,
            COALESCE(SUM(discount) FILTER (WHERE status = 'delivered'), 0)::bigint AS saved
     FROM deliveries WHERE customer_id = $1 AND delivery_date >= $2 AND delivery_date < $3`,
    [req.user.id, `${month}-01`, nextMonth],
  );
  res.json({ month, opening, closing, totals, deliveries: del.delivered, offerSavings: del.saved, transactions: rows });
}));

// ---------- Delivery calendar ----------
// Past and locked days come from deliveries; future days are the live plan.
router.get('/calendar', ah(async (req, res) => {
  const month = v.month(req.query.month);
  const now = new Date();
  const s = await ensureDayState(time.addDays(time.istDate(now), 1), now);
  const first = `${month}-01`;
  const days = [];
  for (let d = first; d.slice(0, 7) === month; d = time.addDays(d, 1)) days.push(d);

  const { rows } = await db.query(
    `SELECT d.delivery_date, d.status, d.reason, d.amount, d.discount, d.event_at, d.proof_photo_url,
       COALESCE(json_agg(json_build_object('name', p.name, 'unit', p.unit, 'quantity', di.quantity)) FILTER (WHERE di.id IS NOT NULL), '[]') AS items
     FROM deliveries d LEFT JOIN delivery_items di ON di.delivery_id = d.id LEFT JOIN products p ON p.id = di.product_id
     WHERE d.customer_id = $1 AND d.delivery_date BETWEEN $2 AND $3 GROUP BY d.id`,
    [req.user.id, days[0], days[days.length - 1]],
  );
  const byDate = Object.fromEntries(rows.map((r) => [r.delivery_date, r]));
  const plan = await loadCustomerPlan(req.user.id);

  const result = days.map((date) => {
    const d = byDate[date];
    if (d) return { date, status: d.status, reason: d.reason, amount: d.amount, discount: d.discount, items: d.items, deliveredAt: d.event_at, photo: d.proof_photo_url };
    if (time.isOrderLocked(date, now, s.orderCutoff)) return { date, status: 'none', items: [] };
    const o = plannedOrder(plan, date);
    if (o.skipped) return { date, status: 'skipped', reason: o.skipKind, items: [] };
    return { date, status: o.items.length ? 'scheduled' : 'none', items: o.items.map(({ name, unit, quantity }) => ({ name, unit, quantity })) };
  });
  res.json({ month, days: result });
}));

// ---------- Offers shown in the app ----------
router.get('/offers', ah(async (_req, res) => {
  const today = time.istDate();
  const { rows } = await db.query('SELECT id, name, description, type, value, is_percent, min_amount, category, eligibility, usage_limit, starts_at, ends_at, is_active FROM offers');
  res.json(rows.filter((o) => isOfferLive(o, today)));
}));

// ---------- Complaints ----------
// Recent deliveries the customer can complain about (last few days).
router.get('/complaints/deliveries', ah(async (req, res) => {
  res.json({ windowDays: complaints.WINDOW_DAYS, types: complaints.TYPES, deliveries: await complaints.recentDeliveries(req.user.id) });
}));

router.get('/complaints', ah(async (req, res) => res.json(await complaints.listForCustomer(req.user.id))));

// Body: { delivery_id, type: spoilt|leaked|missed|other, description?, photo?: base64 JPEG/PNG }
router.post('/complaints', ah(async (req, res) => {
  res.status(201).json(await complaints.createComplaint(req.user.id, req.body));
}));

router.get('/complaints/:id/photo', ah(async (req, res) => {
  const p = await complaints.photo(v.id(req.params.id, 'complaint id'), req.user.id);
  res.setHeader('Content-Type', p.photo_mime);
  res.setHeader('Cache-Control', 'private, max-age=86400');
  res.send(p.photo);
}));

// ---------- Notifications ----------
router.get('/notifications', ah(async (req, res) => {
  const { rows } = await db.query('SELECT * FROM notifications WHERE user_id = $1 ORDER BY created_at DESC LIMIT 50', [req.user.id]);
  res.json(rows);
}));

router.post('/notifications/read', ah(async (req, res) => {
  await db.query('UPDATE notifications SET is_read = true WHERE user_id = $1', [req.user.id]);
  res.json({ ok: true });
}));

router.post('/device-token', ah(async (req, res) => {
  const token = v.str(req.body.token, 'token', { max: 4096 });
  await db.query('INSERT INTO device_tokens (user_id, token) VALUES ($1, $2) ON CONFLICT DO NOTHING', [req.user.id, token]);
  res.json({ ok: true });
}));

module.exports = router;
