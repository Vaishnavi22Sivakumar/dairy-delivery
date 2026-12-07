// One source of truth: a skip before cutoff leaves the demand sheet and the route.
const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { db, resetDb, fixture } = require('./helpers/db');
const time = require('../src/lib/time');
const { demandFor, lockDay } = require('../src/services/orders');

const DATE = '2030-02-10';
let f;
before(async () => {
  await resetDb();
  f = await fixture({ balance: 100000 });
  await db.query(`INSERT INTO subscriptions (customer_id, product_id, quantity, frequency, start_date) VALUES ($1, $2, 2, 'daily', '2030-01-01')`,
    [f.customerId, f.productId]);
});
after(() => db.pool.end());

const beforeCutoff = time.istInstant(time.addDays(DATE, -1), '19:00');
const afterCutoff = time.istInstant(time.addDays(DATE, -1), '20:30');

test('before cutoff the demand sheet is live and unlocked', async () => {
  const d = await demandFor(DATE, beforeCutoff);
  assert.equal(d.locked, false);
  assert.equal(d.products[0].quantity, 2);
});

test('a skip before cutoff removes the quantity from demand', async () => {
  await db.query(`INSERT INTO pauses (customer_id, from_date, to_date, kind) VALUES ($1, $2, $2, 'skip')`, [f.customerId, DATE]);
  const d = await demandFor(DATE, beforeCutoff);
  assert.deepEqual(d.products, []);
});

test('after cutoff the day locks once; the skipped customer is not on the route', async () => {
  const d = await demandFor(DATE, afterCutoff);
  assert.equal(d.locked, true);
  assert.deepEqual(d.products, []);
  assert.equal(await lockDay(DATE), false); // already locked, no duplicates
  const { rows } = await db.query('SELECT status, reason FROM deliveries WHERE delivery_date = $1', [DATE]);
  assert.deepEqual(rows, [{ status: 'skipped', reason: 'skip' }]);
});

test('low balance at lock time skips the delivery instead of overdrawing', async () => {
  const day = '2030-02-11';
  await db.query('UPDATE customers SET wallet_balance = 1000 WHERE user_id = $1', [f.customerId]);
  await lockDay(day);
  const { rows: [d] } = await db.query('SELECT status, reason FROM deliveries WHERE delivery_date = $1', [day]);
  assert.deepEqual(d, { status: 'skipped', reason: 'low_balance' });
});
