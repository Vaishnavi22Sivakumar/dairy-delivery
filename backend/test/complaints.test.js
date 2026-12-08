// Complaints: input checks, photo handling, and refunds that can only happen once.
const { test, before, beforeEach, after, describe } = require('node:test');
const assert = require('node:assert/strict');
const { db, resetDb, fixture } = require('./helpers/db');
const time = require('../src/lib/time');
const c = require('../src/services/complaints');

// Smallest valid images: magic bytes are what we check.
const JPEG = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 0, 0x10, 0x4a, 0x46, 0x49, 0x46, 0, 1]).toString('base64');
const PNG = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0x0d]).toString('base64');

let f;
let adminId;
let deliveryId;
const today = time.istDate();

before(async () => {
  await resetDb();
  f = await fixture({ balance: 100000 });
  ({ rows: [{ id: adminId }] } = await db.query(`INSERT INTO users (phone, name, role) VALUES ('9000000097', 'Admin', 'admin') RETURNING id`));
});
after(() => db.pool.end());

beforeEach(async () => {
  await db.query('DELETE FROM complaints');
  await db.query('DELETE FROM wallet_transactions');
  await db.query('DELETE FROM notifications');
  await db.query('DELETE FROM deliveries');
  await db.query('UPDATE customers SET wallet_balance = 100000');
  deliveryId = await addDelivery(time.addDays(today, -1), 'delivered', 7000);
});

async function addDelivery(date, status, amount) {
  const { rows: [d] } = await db.query(
    `INSERT INTO deliveries (delivery_date, customer_id, rider_id, status, amount) VALUES ($1, $2, $3, $4, $5) RETURNING id`,
    [date, f.customerId, f.riderId, status, amount],
  );
  return d.id;
}
const balance = async () => (await db.query('SELECT wallet_balance FROM customers WHERE user_id = $1', [f.customerId])).rows[0].wallet_balance;
const rejects = (p, status, re) => assert.rejects(p, (e) => e.status === status && (!re || re.test(e.message)));

describe('parsePhoto', () => {
  test('accepts JPEG and PNG, plain or as a data URL', () => {
    assert.equal(c.parsePhoto(JPEG).mime, 'image/jpeg');
    assert.equal(c.parsePhoto(`data:image/png;base64,${PNG}`).mime, 'image/png');
    assert.equal(c.parsePhoto(null), null);
    assert.equal(c.parsePhoto(''), null);
  });

  test('refuses other files even when they claim to be images', () => {
    const gif = Buffer.from('GIF89a......').toString('base64');
    assert.throws(() => c.parsePhoto(`data:image/jpeg;base64,${gif}`), /JPEG or PNG/);
    assert.throws(() => c.parsePhoto('not base64 at all!'), /base64/);
    assert.throws(() => c.parsePhoto(12345), /base64/);
  });

  test('refuses a photo over the size limit', () => {
    const big = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff]), Buffer.alloc(c.MAX_PHOTO_BYTES + 10)]).toString('base64');
    assert.throws(() => c.parsePhoto(big), /too large/);
  });
});

describe('refundToPaise', () => {
  test('rupees to paise, 0 allowed, no negatives or fractions of a paisa', () => {
    assert.equal(c.refundToPaise(35), 3500);
    assert.equal(c.refundToPaise('12.50'), 1250);
    assert.equal(c.refundToPaise(undefined), 0);
    assert.throws(() => c.refundToPaise(-1));
    assert.throws(() => c.refundToPaise(1.234));
    assert.throws(() => c.refundToPaise('abc'));
  });
});

describe('raising a complaint', () => {
  test('spoilt milk with a photo is stored with the photo', async () => {
    const r = await c.createComplaint(f.customerId, { delivery_id: deliveryId, type: 'spoilt', photo: JPEG, description: 'Sour' });
    assert.equal(r.status, 'open');
    assert.equal(r.has_photo, true);
    const p = await c.photo(r.id, f.customerId);
    assert.equal(p.photo_mime, 'image/jpeg');
  });

  test('spoilt or leaked needs a photo; other needs a description', async () => {
    await rejects(c.createComplaint(f.customerId, { delivery_id: deliveryId, type: 'leaked' }), 400, /photo/);
    await rejects(c.createComplaint(f.customerId, { delivery_id: deliveryId, type: 'other' }), 400, /description/);
    await rejects(c.createComplaint(f.customerId, { delivery_id: deliveryId, type: 'broken' }), 400, /type/);
    await rejects(c.createComplaint(f.customerId, { delivery_id: 'x', type: 'missed' }), 400);
  });

  test('a second complaint for the same delivery is a 409 that names the first', async () => {
    const first = await c.createComplaint(f.customerId, { delivery_id: deliveryId, type: 'missed' });
    await assert.rejects(
      c.createComplaint(f.customerId, { delivery_id: deliveryId, type: 'missed' }),
      (e) => e.status === 409 && e.code === 'complaint_exists' && e.details.id === first.id,
    );
  });

  test('only for your own, finished, recent deliveries', async () => {
    const { rows: [other] } = await db.query(`INSERT INTO users (phone, name, role) VALUES ('9100000098', 'Other', 'consumer') RETURNING id`);
    await db.query('INSERT INTO customers (user_id) VALUES ($1)', [other.id]);
    await rejects(c.createComplaint(other.id, { delivery_id: deliveryId, type: 'missed' }), 404);

    const pending = await addDelivery(today, 'pending', 3500);
    await rejects(c.createComplaint(f.customerId, { delivery_id: pending, type: 'missed' }), 400, /once the delivery/);

    const old = await addDelivery(time.addDays(today, -(c.WINDOW_DAYS + 1)), 'delivered', 3500);
    await rejects(c.createComplaint(f.customerId, { delivery_id: old, type: 'missed' }), 400, /days after/);
  });

  test('spoilt on a day that was not delivered points to "Missed delivery"', async () => {
    const nd = await addDelivery(time.addDays(today, -2), 'not_delivered', 3500);
    await rejects(c.createComplaint(f.customerId, { delivery_id: nd, type: 'spoilt', photo: JPEG }), 400, /Missed delivery/);
    const ok = await c.createComplaint(f.customerId, { delivery_id: nd, type: 'missed' });
    assert.equal(ok.status, 'open');
  });

  test('recent deliveries list shows which already have a complaint', async () => {
    await c.createComplaint(f.customerId, { delivery_id: deliveryId, type: 'missed' });
    const list = await c.recentDeliveries(f.customerId);
    assert.equal(list.length, 1);
    assert.equal(list[0].complaint_status, 'open');
  });
});

describe('admin resolve', () => {
  let complaintId;
  beforeEach(async () => {
    ({ id: complaintId } = await c.createComplaint(f.customerId, { delivery_id: deliveryId, type: 'spoilt', photo: PNG }));
  });

  test('resolve with a refund credits the wallet once, even if clicked twice', async () => {
    const r1 = await c.resolveComplaint(adminId, complaintId, { action: 'resolve', refund: 35, note: 'Sorry!' });
    assert.equal(r1.status, 'resolved');
    assert.equal(r1.refund_amount, 3500);
    assert.equal(await balance(), 103500);
    const r2 = await c.resolveComplaint(adminId, complaintId, { action: 'resolve', refund: 35, note: 'Sorry!' });
    assert.equal(r2.already, true);
    assert.equal(await balance(), 103500);
    const { rows } = await db.query(`SELECT * FROM wallet_transactions WHERE type = 'refund'`);
    assert.equal(rows.length, 1);
    assert.equal(rows[0].idempotency_key, `complaint:${complaintId}`);
  });

  test('two admins resolving at the same time still refund once', async () => {
    const results = await Promise.allSettled([
      c.resolveComplaint(adminId, complaintId, { action: 'resolve', refund: 70 }),
      c.resolveComplaint(adminId, complaintId, { action: 'resolve', refund: 70 }),
    ]);
    assert.ok(results.every((r) => r.status === 'fulfilled'));
    assert.equal(await balance(), 107000);
  });

  test('a different decision on a closed complaint is a 409', async () => {
    await c.resolveComplaint(adminId, complaintId, { action: 'resolve', refund: 10 });
    await assert.rejects(c.resolveComplaint(adminId, complaintId, { action: 'resolve', refund: 20 }), (e) => e.code === 'already_closed');
    await assert.rejects(c.resolveComplaint(adminId, complaintId, { action: 'reject', note: 'nope' }), (e) => e.code === 'already_closed');
    assert.equal(await balance(), 101000);
  });

  test('refund cannot exceed what the delivery charged', async () => {
    await rejects(c.resolveComplaint(adminId, complaintId, { action: 'resolve', refund: 70.01 }), 400, /at most ₹70.00/);
    assert.equal(await balance(), 100000);
  });

  test('nothing to refund on a day that was not charged', async () => {
    const nd = await addDelivery(time.addDays(today, -2), 'not_delivered', 3500);
    const m = await c.createComplaint(f.customerId, { delivery_id: nd, type: 'missed' });
    await rejects(c.resolveComplaint(adminId, m.id, { action: 'resolve', refund: 5 }), 400, /Nothing was charged/);
    const r = await c.resolveComplaint(adminId, m.id, { action: 'resolve', note: 'Rider will come early tomorrow' });
    assert.equal(r.status, 'resolved');
    assert.equal(await balance(), 100000);
  });

  test('reject needs a reason and cannot carry a refund; customer is notified', async () => {
    await rejects(c.resolveComplaint(adminId, complaintId, { action: 'reject' }), 400, /note/);
    await rejects(c.resolveComplaint(adminId, complaintId, { action: 'reject', note: 'Photo unclear', refund: 5 }), 400, /refund/);
    await rejects(c.resolveComplaint(adminId, complaintId, { action: 'maybe' }), 400);
    const r = await c.resolveComplaint(adminId, complaintId, { action: 'reject', note: 'Photo shows a different brand' });
    assert.equal(r.status, 'rejected');
    const { rows } = await db.query('SELECT title FROM notifications WHERE user_id = $1', [f.customerId]);
    assert.deepEqual(rows.map((x) => x.title), ['Complaint closed']);
  });

  test('admin queue lists open first and filters by status', async () => {
    assert.equal((await c.listForAdmin()).length, 1);
    await c.resolveComplaint(adminId, complaintId, { action: 'resolve' });
    assert.equal((await c.listForAdmin('open')).length, 0);
    assert.equal((await c.listForAdmin('resolved')).length, 1);
    await rejects(c.listForAdmin('weird'), 400);
  });
});
