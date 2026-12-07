// Rider lockout + offline sync, against a real database with controlled clocks.
const { test, before, beforeEach, after } = require('node:test');
const assert = require('node:assert/strict');
const { db, resetDb, fixture } = require('./helpers/db');
const time = require('../src/lib/time');
const { processAction, decide } = require('../src/services/riderSync');
const { sweepLockout } = require('../src/services/orders');

const DATE = '2030-01-15';
const at = (hhmm) => time.istInstant(DATE, hhmm);
const MIN = 60 * 1000;
let f;
let deliveryId;
let n = 0;

before(async () => { await resetDb(); f = await fixture({ balance: 100000 }); });
after(() => db.pool.end());

beforeEach(async () => {
  n += 1;
  await db.query('DELETE FROM rider_actions');
  await db.query('DELETE FROM locked_days');
  await db.query('DELETE FROM wallet_transactions');
  await db.query('DELETE FROM delivery_items');
  await db.query('DELETE FROM notifications');
  await db.query('DELETE FROM deliveries');
  await db.query('UPDATE customers SET wallet_balance = 100000');
  const { rows: [d] } = await db.query(
    `INSERT INTO deliveries (delivery_date, customer_id, rider_id, status, amount) VALUES ($1, $2, $3, 'pending', 3500) RETURNING id`,
    [DATE, f.customerId, f.riderId],
  );
  deliveryId = d.id;
  await db.query('INSERT INTO locked_days (delivery_date) VALUES ($1)', [DATE]);
});

const delivered = (extra = {}) => ({
  client_action_id: `act-${n}-${Math.random().toString(36).slice(2)}`,
  delivery_id: deliveryId, type: 'delivered', lat: 12.97, lng: 77.64, age_ms: 0, ...extra,
});
const balance = async () => (await db.query('SELECT wallet_balance FROM customers WHERE user_id = $1', [f.customerId])).rows[0].wallet_balance;
const status = async () => (await db.query('SELECT status, reason FROM deliveries WHERE id = $1', [deliveryId])).rows[0];

test('delivered at 06:30 is accepted and charged once', async () => {
  const r = await processAction(f.riderId, delivered(), at('06:30'));
  assert.equal(r.ok, true);
  assert.equal(await balance(), 100000 - 3500);
});

test('lockout: delivered at 07:00 server time is refused and not charged', async () => {
  const r = await processAction(f.riderId, delivered(), at('07:00'));
  assert.equal(r.ok, false);
  assert.equal(r.code, 'locked_out');
  assert.equal(await balance(), 100000);
});

test('lockout: a phone clock set back does not help (device_time is not trusted)', async () => {
  const r = await processAction(f.riderId, delivered({ device_time: at('06:00').toISOString() }), at('07:10'));
  assert.equal(r.code, 'locked_out');
});

test('offline: tapped 06:55, synced 07:20 (age 25 min) is accepted', async () => {
  const r = await processAction(f.riderId, delivered({ age_ms: 25 * MIN }), at('07:20'));
  assert.equal(r.ok, true);
  assert.equal(new Date(r.event_at).toISOString(), at('06:55').toISOString());
});

test('offline: tapped 07:05, synced 07:20 is refused', async () => {
  const r = await processAction(f.riderId, delivered({ age_ms: 15 * MIN }), at('07:20'));
  assert.equal(r.code, 'locked_out');
});

test('offline: replaying the same action never charges twice', async () => {
  const a = delivered({ age_ms: 5 * MIN });
  const r1 = await processAction(f.riderId, a, at('06:40'));
  const r2 = await processAction(f.riderId, a, at('06:45'));
  const r3 = await processAction(f.riderId, a, at('09:00')); // even after lockout, replay returns the original answer
  assert.equal(r1.ok, true);
  assert.equal(r2.replay, true);
  assert.equal(r3.replay, true);
  assert.equal(r3.ok, true);
  assert.equal(await balance(), 100000 - 3500);
});

test('offline: the same action synced in parallel is applied once', async () => {
  const a = delivered();
  await Promise.all(Array.from({ length: 8 }, () => processAction(f.riderId, a, at('06:30'))));
  assert.equal(await balance(), 100000 - 3500);
  const { rows } = await db.query(`SELECT COUNT(*)::int AS n FROM wallet_transactions WHERE type = 'delivery'`);
  assert.equal(rows[0].n, 1);
});

test('two different taps on the same stop charge once', async () => {
  await processAction(f.riderId, delivered(), at('06:30'));
  const r = await processAction(f.riderId, delivered(), at('06:31'));
  assert.equal(r.already, true);
  assert.equal(await balance(), 100000 - 3500);
});

test('not delivered needs a reason and never charges', async () => {
  const bad = await processAction(f.riderId, { ...delivered(), type: 'not_delivered' }, at('06:30'));
  assert.equal(bad.code, 'invalid');
  const r = await processAction(f.riderId, { ...delivered(), type: 'not_delivered', reason: 'gate_locked' }, at('06:30'));
  assert.equal(r.ok, true);
  assert.equal(await balance(), 100000);
});

test('delivered needs proof (photo or GPS)', async () => {
  const r = await processAction(f.riderId, { ...delivered(), lat: undefined, lng: undefined }, at('06:30'));
  assert.equal(r.code, 'invalid');
});

test('sweep at lockout marks open stops "missed delivery window" without charging', async () => {
  await sweepLockout(DATE);
  assert.deepEqual(await status(), { status: 'not_delivered', reason: 'missed_delivery_window' });
  assert.equal(await balance(), 100000);
});

test('a queued tap from before lockout still counts after the sweep', async () => {
  await sweepLockout(DATE);
  const r = await processAction(f.riderId, delivered({ age_ms: 30 * MIN }), at('07:20')); // tapped 06:50
  assert.equal(r.ok, true);
  assert.equal((await status()).status, 'delivered');
  assert.equal(await balance(), 100000 - 3500);
});

test('another rider cannot mark this stop', async () => {
  const { rows: [other] } = await db.query(`INSERT INTO users (phone, name, role) VALUES ('9000000098', 'Other', 'rider') RETURNING id`);
  const r = await processAction(other.id, delivered(), at('06:30'));
  assert.equal(r.code, 'not_found');
});

test('decide(): skipped stops cannot be delivered', () => {
  const r = decide({ delivery_date: DATE, status: 'skipped' }, { type: 'delivered' }, at('06:00'), { riderLockout: '07:00', orderCutoff: '20:00' });
  assert.equal(r.code, 'skipped');
});
