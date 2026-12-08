// Cash on delivery: the rider records cash at a stop, online or from the offline
// queue, and it is credited to the customer's wallet exactly once.
const { test, before, beforeEach, after } = require('node:test');
const assert = require('node:assert/strict');
const { db, resetDb, fixture } = require('./helpers/db');
const time = require('../src/lib/time');
const { processAction, validate } = require('../src/services/riderSync');
const { lockDay } = require('../src/services/orders');

const DATE = '2030-01-15';
const at = (hhmm) => time.istInstant(DATE, hhmm);
let f;
let deliveryId;
let n = 0;

before(async () => { await resetDb(); f = await fixture({ balance: 0 }); });
after(() => db.pool.end());

beforeEach(async () => {
  n += 1;
  for (const t of ['rider_actions', 'locked_days', 'wallet_transactions', 'delivery_items', 'notifications', 'deliveries', 'subscriptions']) {
    await db.query(`DELETE FROM ${t}`);
  }
  await db.query(`UPDATE customers SET wallet_balance = 0, payment_mode = 'cod'`);
  const { rows: [d] } = await db.query(
    `INSERT INTO deliveries (delivery_date, customer_id, rider_id, status, amount) VALUES ($1, $2, $3, 'pending', 3500) RETURNING id`,
    [DATE, f.customerId, f.riderId],
  );
  deliveryId = d.id;
  await db.query('INSERT INTO locked_days (delivery_date) VALUES ($1)', [DATE]);
});

const delivered = (extra = {}) => ({
  client_action_id: `cash-${n}-${Math.random().toString(36).slice(2)}`,
  delivery_id: deliveryId, type: 'delivered', lat: 12.97, lng: 77.64, age_ms: 0, ...extra,
});
const balance = async () => (await db.query('SELECT wallet_balance FROM customers WHERE user_id = $1', [f.customerId])).rows[0].wallet_balance;
const cashOnStop = async () => (await db.query('SELECT cash_collected FROM deliveries WHERE id = $1', [deliveryId])).rows[0].cash_collected;

test('validate(): cash must be whole paise in range, and only with Delivered', () => {
  const base = delivered();
  assert.equal(validate({ ...base, cash_collected: 3500 }), null);
  assert.equal(validate({ ...base, cash_collected: 0 }), null);
  assert.match(validate({ ...base, cash_collected: 35.5 }), /cash_collected/);
  assert.match(validate({ ...base, cash_collected: -1 }), /cash_collected/);
  assert.match(validate({ ...base, cash_collected: 2000000 }), /cash_collected/);
  assert.match(validate({ ...base, cash_collected: '3500' }), /cash_collected/);
  assert.match(validate({ ...base, type: 'not_delivered', reason: 'gate_locked', cash_collected: 100 }), /Delivered/);
});

test('delivered with cash: charged for milk, credited for cash, stop shows the cash', async () => {
  const r = await processAction(f.riderId, delivered({ cash_collected: 3500 }), at('06:30'));
  assert.equal(r.ok, true);
  assert.equal(r.cash_collected, 3500);
  assert.equal(await balance(), 0); // -3500 milk + 3500 cash
  assert.equal(await cashOnStop(), 3500);
  const { rows } = await db.query(`SELECT idempotency_key, meta FROM wallet_transactions WHERE type = 'cash'`);
  assert.equal(rows.length, 1);
  assert.equal(rows[0].idempotency_key, `cash:${deliveryId}`);
  assert.equal(rows[0].meta.rider_id, f.riderId);
});

test('offline replay of the same action never records the cash twice', async () => {
  const a = delivered({ cash_collected: 7000, age_ms: 10 * 60 * 1000 });
  await processAction(f.riderId, a, at('06:40'));
  const r2 = await processAction(f.riderId, a, at('06:50'));
  await Promise.all(Array.from({ length: 5 }, () => processAction(f.riderId, a, at('06:55'))));
  assert.equal(r2.replay, true);
  assert.equal(await balance(), 3500);
  assert.equal(await cashOnStop(), 7000);
});

test('a second Delivered tap can add cash forgotten the first time, but only once', async () => {
  await processAction(f.riderId, delivered(), at('06:30'));
  assert.equal(await balance(), -3500);
  const r = await processAction(f.riderId, delivered({ cash_collected: 3500 }), at('06:35'));
  assert.equal(r.already, true);
  assert.equal(r.cash_collected, 3500);
  const again = await processAction(f.riderId, delivered({ cash_collected: 5000 }), at('06:36'));
  assert.equal(again.cash_collected, undefined);
  assert.equal(await balance(), 0);
  assert.equal(await cashOnStop(), 3500);
});

test('cash on a stop refused at lockout is not recorded', async () => {
  const r = await processAction(f.riderId, delivered({ cash_collected: 3500 }), at('07:30'));
  assert.equal(r.code, 'locked_out');
  assert.equal(await balance(), 0);
  assert.equal(await cashOnStop(), 0);
});

test('COD customers are not skipped for low balance when the day locks', async () => {
  const date = '2030-02-01';
  await db.query(`INSERT INTO subscriptions (customer_id, product_id, quantity, frequency, start_date) VALUES ($1, $2, 1, 'daily', '2030-01-01')`,
    [f.customerId, f.productId]);
  await lockDay(date);
  const { rows: [d] } = await db.query('SELECT status FROM deliveries WHERE customer_id = $1 AND delivery_date = $2', [f.customerId, date]);
  assert.equal(d.status, 'pending');

  // A prepaid customer with the same empty wallet is skipped.
  await db.query(`UPDATE customers SET payment_mode = 'wallet'`);
  await lockDay('2030-02-02');
  const { rows: [w] } = await db.query('SELECT status, reason FROM deliveries WHERE customer_id = $1 AND delivery_date = $2', [f.customerId, '2030-02-02']);
  assert.deepEqual(w, { status: 'skipped', reason: 'low_balance' });
});
