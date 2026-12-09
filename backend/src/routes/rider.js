// Rider app API.
const express = require('express');
const crypto = require('crypto');
const db = require('../db');
const time = require('../lib/time');
const { ah, badRequest } = require('../lib/errors');
const { requireAuth } = require('../middleware/auth');
const { ensureDayState } = require('../services/orders');
const { processAction, NOT_DELIVERED_REASONS } = require('../services/riderSync');
const v = require('../lib/validate');

const router = express.Router();
router.use(requireAuth('rider'));

const mapsUrl = (s) => (s.lat != null && s.lng != null
  ? `https://www.google.com/maps/dir/?api=1&destination=${s.lat},${s.lng}`
  : `https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(s.address)}`);

// Today's route: ordered stops + load summary. The app caches this for offline use.
router.get('/route', ah(async (req, res) => {
  const now = new Date();
  const date = time.istDate(now);
  const s = await ensureDayState(date, now);

  const { rows: stops } = await db.query(
    `SELECT d.id, d.route_order, d.status, d.reason, d.amount, d.event_at, d.bottles_collected, d.cash_collected,
            c.payment_mode,
            -- Cash on delivery: what to collect, i.e. the balance due once today's milk is charged.
            CASE WHEN c.payment_mode = 'cod'
              THEN GREATEST(0, -(c.wallet_balance - CASE WHEN d.status = 'pending' THEN d.amount ELSE 0 END)) ELSE 0 END::bigint AS cash_due,
            u.name AS customer_name, u.phone, c.address, c.lat, c.lng, c.delivery_instructions,
            COALESCE(json_agg(json_build_object('product_id', p.id, 'name', p.name, 'unit', p.unit, 'quantity', di.quantity)
              ORDER BY p.id) FILTER (WHERE di.id IS NOT NULL), '[]') AS items
     FROM deliveries d
     JOIN users u ON u.id = d.customer_id JOIN customers c ON c.user_id = d.customer_id
     LEFT JOIN delivery_items di ON di.delivery_id = d.id LEFT JOIN products p ON p.id = di.product_id
     WHERE d.rider_id = $1 AND d.delivery_date = $2 AND d.status <> 'skipped'
     GROUP BY d.id, u.id, c.user_id ORDER BY d.route_order, d.id`,
    [req.user.id, date],
  );

  // Load summary: what to pick up from the hub at shift start.
  const load = {};
  for (const st of stops) {
    for (const it of st.items) {
      (load[it.product_id] ||= { product_id: it.product_id, name: it.name, unit: it.unit, quantity: 0 }).quantity += it.quantity;
    }
  }
  const counts = stops.reduce((m, st) => { m[st.status] = (m[st.status] || 0) + 1; return m; }, {});
  const lockoutAt = time.lockoutInstant(date, s.riderLockout);

  res.json({
    date,
    serverTime: now.toISOString(),
    lockoutAt: lockoutAt.toISOString(),
    lockoutTime: s.riderLockout,
    isLockedOut: now >= lockoutAt,
    cash: {
      collected: stops.reduce((m, st) => m + Number(st.cash_collected), 0),
      stops: stops.filter((st) => st.cash_collected > 0).length,
    },
    counts: { total: stops.length, pending: counts.pending || 0, delivered: counts.delivered || 0, not_delivered: counts.not_delivered || 0 },
    loadSummary: Object.values(load).sort((a, b) => a.product_id - b.product_id),
    notDeliveredReasons: NOT_DELIVERED_REASONS,
    stops: stops.map((st) => ({ ...st, mapsUrl: mapsUrl(st) })),
  });
}));

// Mark one stop while online. Same code path as the offline sync.
router.post('/stops/:id/mark', ah(async (req, res) => {
  const action = {
    ...req.body,
    delivery_id: v.id(req.params.id, 'stop id'),
    client_action_id: req.body.client_action_id || crypto.randomUUID(),
    age_ms: req.body.age_ms ?? 0,
  };
  const now = new Date();
  await ensureDayState(time.istDate(now), now);
  const result = await processAction(req.user.id, action, now);
  res.status(result.ok ? 200 : (result.code === 'invalid' ? 400 : 409)).json(result);
}));

// Replay the offline queue. Each action is applied at most once; replays return the original result.
router.post('/sync', ah(async (req, res) => {
  const actions = req.body.actions;
  if (!Array.isArray(actions) || actions.length > 500) throw badRequest('actions must be an array of at most 500');
  if (!actions.length) return res.json({ serverTime: new Date().toISOString(), results: [] });
  const now = new Date();
  await ensureDayState(time.istDate(now), now);
  const results = [];
  for (const a of actions) {
    // One at a time, in the order the rider did them.
    // eslint-disable-next-line no-await-in-loop
    results.push(await processAction(req.user.id, a, now));
  }
  res.json({ serverTime: now.toISOString(), results });
}));

// Let the rider reorder today's stops. Body: { delivery_ids: [ordered ids] }
router.put('/route/order', ah(async (req, res) => {
  const ids = v.idList(req.body.delivery_ids, 'delivery_ids', { max: 500 });
  const date = time.istDate();
  const { rows: mine } = await db.query(
    'SELECT id FROM deliveries WHERE id = ANY($1::int[]) AND rider_id = $2 AND delivery_date = $3', [ids, req.user.id, date],
  );
  if (mine.length !== ids.length) throw badRequest('Some stops are not on your route today. Pull to refresh and try again.');
  await db.withTransaction(async (client) => {
    for (let i = 0; i < ids.length; i += 1) {
      await client.query(
        'UPDATE deliveries SET route_order = $1 WHERE id = $2 AND rider_id = $3 AND delivery_date = $4',
        [i + 1, ids[i], req.user.id, date],
      );
    }
  });
  res.json({ ok: true });
}));

module.exports = router;
