// Turning subscriptions into a day's orders.
//
// Before a date's cutoff, its orders are computed live from subscriptions,
// pauses and add-ons (so a skip instantly leaves the demand sheet).
// At or after the cutoff, the date is "locked": we write one `deliveries` row
// per customer, with prices and offers frozen. The rider's route, the admin's
// demand sheet and the consumer's calendar all read those same rows.
//
// There is no cron job: the first request that needs a locked date locks it
// (free hosting tiers sleep, so a scheduler can't be relied on). A Postgres
// advisory lock makes sure two requests can't lock the same date twice.
const db = require('../db');
const time = require('../lib/time');
const { buildCustomerOrder } = require('../lib/schedule');
const { priceDelivery } = require('../lib/offers');
const { getSettings } = require('./settings');
const { notify } = require('./notify');

/** Load everything needed to compute orders for `date`. */
async function loadOrderInputs(client, date) {
  const [subs, pauses, addons, products, customers, offers, usage, history] = await Promise.all([
    client.query(`SELECT * FROM subscriptions WHERE start_date <= $1 AND (end_date IS NULL OR end_date >= $1)`, [date]),
    client.query(`SELECT * FROM pauses WHERE from_date <= $1 AND to_date >= $1`, [date]),
    client.query(`SELECT * FROM addons WHERE delivery_date = $1`, [date]),
    client.query(`SELECT * FROM products`),
    client.query(`SELECT c.*, u.name FROM customers c JOIN users u ON u.id = c.user_id`),
    client.query(`SELECT * FROM offers WHERE type = 'intro_price'`),
    client.query(`SELECT customer_id, offer_id, COUNT(*)::int AS n FROM offer_redemptions GROUP BY 1, 2`),
    client.query(`SELECT DISTINCT customer_id FROM deliveries WHERE status = 'delivered' AND delivery_date < $1`, [date]),
  ]);
  const byCustomer = (rows) => rows.reduce((m, r) => { (m[r.customer_id] ||= []).push(r); return m; }, {});
  const usageByCustomer = {};
  for (const r of usage.rows) (usageByCustomer[r.customer_id] ||= {})[r.offer_id] = r.n;
  return {
    subs: byCustomer(subs.rows),
    pauses: byCustomer(pauses.rows),
    addons: byCustomer(addons.rows),
    products: Object.fromEntries(products.rows.map((p) => [p.id, p])),
    customers: customers.rows,
    offers: offers.rows,
    usageByCustomer,
    hadDelivery: new Set(history.rows.map((r) => r.customer_id)),
  };
}

/** Compute every customer's order for `date` without writing anything. */
function computeOrders(inputs, date) {
  return inputs.customers.map((c) => {
    const order = buildCustomerOrder({
      subscriptions: inputs.subs[c.user_id] || [],
      pauses: inputs.pauses[c.user_id] || [],
      addons: inputs.addons[c.user_id] || [],
      date,
    });
    const items = order.items.map((it) => {
      const p = inputs.products[it.product_id];
      return { ...it, unit_price: p.price, category: p.category, name: p.name, unit: p.unit };
    });
    const price = priceDelivery(items, inputs.offers, {
      date,
      usage: inputs.usageByCustomer[c.user_id] || {},
      isNewCustomer: !inputs.hadDelivery.has(c.user_id),
    });
    return { customer: c, items, skipped: order.skipped, skipKind: order.skipKind, price };
  }).filter((o) => o.items.length || o.skipped);
}

/** Write the deliveries for `date`. Safe to call many times. */
async function lockDay(date) {
  return db.withTransaction(async (client) => {
    await client.query('SELECT pg_advisory_xact_lock(hashtext($1))', [`lock-day:${date}`]);
    const { rows: [already] } = await client.query('SELECT 1 FROM locked_days WHERE delivery_date = $1', [date]);
    if (already) return false;

    const orders = computeOrders(await loadOrderInputs(client, date), date);
    for (const o of orders) {
      const c = o.customer;
      let status = 'pending';
      let reason = null;
      if (o.skipped) {
        status = 'skipped';
        reason = o.skipKind; // 'skip' or 'vacation'
      } else if (c.payment_mode !== 'cod' && c.wallet_balance < o.price.net) {
        // Prepaid business: no balance, no delivery. Customer is told right away.
        // Cash-on-delivery customers pay the rider at the door, so they are never skipped here.
        status = 'skipped';
        reason = 'low_balance';
        await notify(client, c.user_id, 'Delivery skipped: low balance',
          `Your wallet couldn't cover tomorrow's order of ₹${(o.price.net / 100).toFixed(2)}. Recharge to resume.`);
      }
      const { rows: [d] } = await client.query(
        `INSERT INTO deliveries (delivery_date, customer_id, rider_id, route_order, status, reason, amount, discount, offer_id)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)
         ON CONFLICT (delivery_date, customer_id) DO NOTHING RETURNING id`,
        [date, c.user_id, c.rider_id, c.route_order, status, reason,
          status === 'pending' ? o.price.net : 0, status === 'pending' ? o.price.discount : 0,
          status === 'pending' && o.price.offer ? o.price.offer.id : null],
      );
      if (d && status === 'pending') {
        for (const it of o.items) {
          await client.query(
            'INSERT INTO delivery_items (delivery_id, product_id, quantity, unit_price, source) VALUES ($1, $2, $3, $4, $5)',
            [d.id, it.product_id, it.quantity, it.unit_price, it.source],
          );
        }
      }
    }
    await client.query('INSERT INTO locked_days (delivery_date) VALUES ($1)', [date]);
    return true;
  });
}

/**
 * At the rider lockout, every stop still pending becomes Not delivered with
 * reason "missed_delivery_window". Nobody is charged for these.
 */
async function sweepLockout(date) {
  return db.withTransaction(async (client) => {
    await client.query('SELECT pg_advisory_xact_lock(hashtext($1))', [`sweep:${date}`]);
    const { rows: [day] } = await client.query('SELECT swept_at FROM locked_days WHERE delivery_date = $1', [date]);
    if (!day || day.swept_at) return 0;
    const { rows } = await client.query(
      `UPDATE deliveries SET status = 'not_delivered', reason = 'missed_delivery_window', synced_at = now()
       WHERE delivery_date = $1 AND status = 'pending' RETURNING customer_id`, [date],
    );
    for (const r of rows) {
      await notify(client, r.customer_id, 'Delivery missed',
        'Sorry, we could not deliver this morning. You have not been charged.');
    }
    await client.query('UPDATE locked_days SET swept_at = now() WHERE delivery_date = $1', [date]);
    return rows.length;
  });
}

/**
 * Make sure `date` is in the right state for `now`: locked if past its
 * cutoff, swept if past its lockout. Call before reading deliveries.
 */
async function ensureDayState(date, now = new Date()) {
  const s = await getSettings();
  // Earlier days might never have been touched (e.g. server asleep), so catch up a few.
  for (let back = 3; back >= 0; back -= 1) {
    const d = time.addDays(date, -back);
    if (time.isOrderLocked(d, now, s.orderCutoff)) await lockDay(d);
    if (time.isAfterLockout(d, now, s.riderLockout)) await sweepLockout(d);
  }
  return s;
}

/**
 * Product totals for `date`. Live (from subscriptions) before cutoff,
 * read from locked deliveries after it.
 */
async function demandFor(date, now = new Date()) {
  const s = await ensureDayState(date, now);
  const locked = time.isOrderLocked(date, now, s.orderCutoff);
  let rows;
  if (locked) {
    ({ rows } = await db.query(
      `SELECT p.id AS product_id, p.name, p.unit, SUM(di.quantity)::int AS quantity,
              COUNT(DISTINCT d.customer_id)::int AS customers
       FROM delivery_items di JOIN deliveries d ON d.id = di.delivery_id JOIN products p ON p.id = di.product_id
       WHERE d.delivery_date = $1 AND d.status <> 'skipped'
       GROUP BY p.id ORDER BY p.id`, [date],
    ));
  } else {
    const orders = computeOrders(await loadOrderInputs(db, date), date).filter((o) => !o.skipped);
    const totals = {};
    for (const o of orders) {
      for (const it of o.items) {
        const t = (totals[it.product_id] ||= { product_id: it.product_id, name: it.name, unit: it.unit, quantity: 0, customers: new Set() });
        t.quantity += it.quantity;
        t.customers.add(o.customer.user_id);
      }
    }
    rows = Object.values(totals).map((t) => ({ ...t, customers: t.customers.size })).sort((a, b) => a.product_id - b.product_id);
  }
  return { date, locked, cutoffAt: time.cutoffInstant(date, s.orderCutoff).toISOString(), products: rows };
}

module.exports = { loadOrderInputs, computeOrders, lockDay, sweepLockout, ensureDayState, demandFor };
