// HTTP-level tests for error edge cases on every route group: bad input must
// come back as a clear 4xx with a message, never a 500, and retries must be safe.
const { test, before, after, describe } = require('node:test');
const assert = require('node:assert/strict');
const { db, resetDb, fixture } = require('./helpers/db');
const { createApp } = require('../src/app');
const { signToken } = require('../src/middleware/auth');
const time = require('../src/lib/time');

let server;
let base;
let f;
let admin;
let consumer;
let rider;

const day = (n) => time.addDays(time.istDate(), n);

async function call(method, path, { token, body, raw, headers = {} } = {}) {
  const h = { ...headers };
  if (token) h.authorization = `Bearer ${token}`;
  if (body !== undefined || raw !== undefined) h['content-type'] = 'application/json';
  const res = await fetch(base + path, { method, headers: h, body: raw !== undefined ? raw : body !== undefined ? JSON.stringify(body) : undefined });
  const text = await res.text();
  let json = null;
  try { json = JSON.parse(text); } catch { /* CSV or empty */ }
  return { status: res.status, body: json, text };
}

before(async () => {
  await resetDb();
  f = await fixture({ balance: 50000 });
  const { rows: [a] } = await db.query(`INSERT INTO users (phone, name, role) VALUES ('9000000098', 'Admin', 'admin') RETURNING id, role`);
  admin = signToken(a);
  consumer = signToken({ id: f.customerId, role: 'consumer' });
  rider = signToken({ id: f.riderId, role: 'rider' });
  server = createApp().listen(0);
  base = `http://127.0.0.1:${server.address().port}`;
});
after(async () => { server.close(); await db.pool.end(); });

describe('every route', () => {
  test('malformed JSON is a 400, not a 500', async () => {
    const r = await call('POST', '/auth/otp/request', { raw: '{"phone": ' });
    assert.equal(r.status, 400);
    assert.equal(r.body.error.code, 'invalid_json');
  });

  test('unknown route is a 404 with a JSON error', async () => {
    const r = await call('GET', '/nope');
    assert.equal(r.status, 404);
    assert.equal(r.body.error.code, 'not_found');
  });

  test('no token, a bad token, or a deleted account is a 401', async () => {
    assert.equal((await call('GET', '/me/home')).status, 401);
    assert.equal((await call('GET', '/me/home', { token: 'abc.def.ghi' })).status, 401);
    const ghost = signToken({ id: 999999, role: 'consumer' });
    assert.equal((await call('GET', '/me/home', { token: ghost })).status, 401);
  });

  test('the wrong role is a 403', async () => {
    assert.equal((await call('GET', '/admin/products', { token: consumer })).status, 403);
    assert.equal((await call('GET', '/rider/route', { token: admin })).status, 403);
    assert.equal((await call('GET', '/me/home', { token: rider })).status, 403);
  });
});

describe('auth', () => {
  test('rejects a phone that is not a 10 digit Indian mobile', async () => {
    for (const phone of ['12345', '1234567890', '98765432101234', '', null]) {
      const r = await call('POST', '/auth/otp/request', { body: { phone } });
      assert.equal(r.status, 400, `phone ${phone}`);
    }
    assert.equal((await call('POST', '/auth/otp/request', { body: { phone: '+91 98765 43210' } })).status, 200);
  });

  test('a code that is not 6 digits is a 400, a wrong one a 401', async () => {
    assert.equal((await call('POST', '/auth/otp/verify', { body: { phone: '9876500001', otp: '12' } })).status, 400);
    assert.equal((await call('POST', '/auth/otp/verify', { body: { phone: '9876500001', otp: '000000' } })).status, 401);
  });

  test('too many wrong codes locks the number for a while', async () => {
    let last;
    for (let i = 0; i < 11; i += 1) {
      // eslint-disable-next-line no-await-in-loop
      last = await call('POST', '/auth/otp/verify', { body: { phone: '9876500002', otp: '000000' } });
    }
    assert.equal(last.status, 429);
    assert.equal((await call('POST', '/auth/otp/verify', { body: { phone: '9876500002', otp: '123456' } })).status, 429);
  });

  test('two verify taps at once create one account', async () => {
    const both = await Promise.all([1, 2].map(() => call('POST', '/auth/otp/verify', { body: { phone: '9876500003', otp: '123456' } })));
    assert.deepEqual(both.map((r) => r.status), [200, 200]);
    const { rows } = await db.query(`SELECT COUNT(*)::int AS n FROM users WHERE phone = '9876500003'`);
    assert.equal(rows[0].n, 1);
  });
});

describe('consumer', () => {
  test('profile: empty, too short, bad coordinates are 400; a good update saves', async () => {
    assert.equal((await call('PUT', '/me/profile', { token: consumer, body: {} })).status, 400);
    assert.equal((await call('PUT', '/me/profile', { token: consumer, body: { name: 'A' } })).status, 400);
    assert.equal((await call('PUT', '/me/profile', { token: consumer, body: { name: 42 } })).status, 400);
    assert.equal((await call('PUT', '/me/profile', { token: consumer, body: { lat: 200, lng: 77 } })).status, 400);
    assert.equal((await call('PUT', '/me/profile', { token: consumer, body: { delivery_instructions: 'x'.repeat(201) } })).status, 400);
    const ok = await call('PUT', '/me/profile', { token: consumer, body: { name: '  Asha  ', address: '12 MG Road, Bengaluru', delivery_instructions: 'Ring the bell' } });
    assert.equal(ok.status, 200);
    const me = await call('GET', '/me/profile', { token: consumer });
    assert.equal(me.body.name, 'Asha');
  });

  test('subscription: bad quantity, frequency, weekdays, product and dates are 400', async () => {
    const good = { product_id: f.productId, quantity: 1, frequency: 'daily', start_date: day(3) };
    const bad = [
      { quantity: 0 }, { quantity: 21 }, { quantity: 'abc' }, { quantity: 1.5 },
      { frequency: 'hourly' }, { frequency: 'weekdays', weekdays: [] }, { frequency: 'weekdays', weekdays: [7] }, { frequency: 'weekdays', weekdays: 'mon' },
      { product_id: 99999 }, { product_id: 'x' },
      { start_date: '2026-02-30' }, { start_date: '08-12-2026' }, { start_date: day(400) },
    ];
    for (const b of bad) {
      // eslint-disable-next-line no-await-in-loop
      const r = await call('POST', '/me/subscriptions', { token: consumer, body: { ...good, ...b } });
      assert.equal(r.status, 400, JSON.stringify(b));
      assert.ok(r.body.error.message.length > 5);
    }
    assert.equal((await call('POST', '/me/subscriptions', { token: consumer, body: good })).status, 201);
  });

  test('subscription ids: not a number is 400, someone else\'s is 404', async () => {
    assert.equal((await call('PATCH', '/me/subscriptions/abc', { token: consumer, body: { quantity: 2 } })).status, 400);
    assert.equal((await call('PATCH', '/me/subscriptions/99999', { token: consumer, body: { quantity: 2 } })).status, 404);
    assert.equal((await call('DELETE', '/me/subscriptions/0', { token: consumer })).status, 400);
  });

  test('skipping the same day twice keeps one skip', async () => {
    const d = day(4);
    const a = await call('POST', '/me/skip', { token: consumer, body: { date: d } });
    const b = await call('POST', '/me/skip', { token: consumer, body: { date: d } });
    assert.equal(a.status, 201);
    assert.equal(b.status, 200);
    assert.equal(b.body.alreadySkipped, true);
    const { rows } = await db.query(`SELECT COUNT(*)::int AS n FROM pauses WHERE customer_id = $1 AND from_date = $2 AND kind = 'skip'`, [f.customerId, d]);
    assert.equal(rows[0].n, 1);
  });

  test('skip: a bad date is 400, too far ahead is 400', async () => {
    assert.equal((await call('POST', '/me/skip', { token: consumer, body: { date: 'tomorrow' } })).status, 400);
    assert.equal((await call('POST', '/me/skip', { token: consumer, body: { date: day(500) } })).status, 400);
  });

  test('vacation: reversed, too long and overlapping ranges are refused', async () => {
    assert.equal((await call('POST', '/me/pauses', { token: consumer, body: { from_date: day(10), to_date: day(8) } })).status, 400);
    assert.equal((await call('POST', '/me/pauses', { token: consumer, body: { from_date: day(10), to_date: day(120) } })).status, 400);
    assert.equal((await call('POST', '/me/pauses', { token: consumer, body: { from_date: day(10), to_date: day(15) } })).status, 201);
    const clash = await call('POST', '/me/pauses', { token: consumer, body: { from_date: day(14), to_date: day(18) } });
    assert.equal(clash.status, 409);
    assert.equal(clash.body.error.code, 'overlap');
    assert.equal((await call('DELETE', '/me/pauses/abc', { token: consumer })).status, 400);
    assert.equal((await call('DELETE', '/me/pauses/99999', { token: consumer })).status, 404);
  });

  test('add-on: bad quantity or product is 400, unknown id to delete is 404', async () => {
    assert.equal((await call('POST', '/me/addons', { token: consumer, body: { product_id: f.productId, quantity: 0, date: day(3) } })).status, 400);
    assert.equal((await call('POST', '/me/addons', { token: consumer, body: { product_id: 424242, quantity: 1, date: day(3) } })).status, 400);
    assert.equal((await call('DELETE', '/me/addons/99999', { token: consumer })).status, 404);
  });

  test('statement and calendar reject a month that does not exist', async () => {
    for (const m of ['2026-13', '2026-00', 'december', '26-12']) {
      // eslint-disable-next-line no-await-in-loop
      assert.equal((await call('GET', `/me/statement?month=${m}`, { token: consumer })).status, 400, m);
      // eslint-disable-next-line no-await-in-loop
      assert.equal((await call('GET', `/me/calendar?month=${m}`, { token: consumer })).status, 400, m);
    }
    assert.equal((await call('GET', `/me/calendar?month=${day(0).slice(0, 7)}`, { token: consumer })).status, 200);
  });

  test('device token is required', async () => {
    assert.equal((await call('POST', '/me/device-token', { token: consumer, body: {} })).status, 400);
  });
});

describe('admin', () => {
  test('product: missing fields, bad prices and duplicates are refused', async () => {
    const good = { name: 'Toned Milk', unit: '1 L', price: 60, category: 'milk' };
    for (const b of [{ name: '' }, { unit: undefined }, { price: 0 }, { price: -5 }, { price: 'abc' }, { price: 12.345 }, { price: 200000 }, { is_active: 'yes' }]) {
      // eslint-disable-next-line no-await-in-loop
      const r = await call('POST', '/admin/products', { token: admin, body: { ...good, ...b } });
      assert.equal(r.status, 400, JSON.stringify(b));
    }
    const created = await call('POST', '/admin/products', { token: admin, body: good });
    assert.equal(created.status, 201);
    assert.equal(created.body.price, 6000);
    assert.equal((await call('POST', '/admin/products', { token: admin, body: { ...good, name: 'toned milk' } })).status, 409);
    assert.equal((await call('PATCH', '/admin/products/abc', { token: admin, body: { price: 10 } })).status, 400);
    assert.equal((await call('PATCH', '/admin/products/99999', { token: admin, body: { price: 10 } })).status, 404);
    assert.equal((await call('PATCH', `/admin/products/${created.body.id}`, { token: admin, body: {} })).status, 400);
    assert.equal((await call('PATCH', `/admin/products/${created.body.id}`, { token: admin, body: { is_active: false } })).body.is_active, false);
  });

  test('wallet adjust: unknown customer 404, short reason 400, overdraw 400, double click applies once', async () => {
    const body = { type: 'credit', amount: 50, reason: 'Goodwill credit', request_id: 'click-1' };
    assert.equal((await call('POST', '/admin/customers/99999/wallet', { token: admin, body })).status, 404);
    assert.equal((await call('POST', `/admin/customers/${f.customerId}/wallet`, { token: admin, body: { ...body, reason: 'x' } })).status, 400);
    assert.equal((await call('POST', `/admin/customers/${f.customerId}/wallet`, { token: admin, body: { ...body, request_id: undefined } })).status, 400);
    assert.equal((await call('POST', `/admin/customers/${f.customerId}/wallet`, { token: admin, body: { ...body, type: 'refund' } })).status, 400);
    const before = (await db.query('SELECT wallet_balance FROM customers WHERE user_id = $1', [f.customerId])).rows[0].wallet_balance;
    const over = await call('POST', `/admin/customers/${f.customerId}/wallet`, { token: admin, body: { ...body, type: 'debit', amount: 99999, request_id: 'big' } });
    assert.equal(over.status, 400);
    const [a, b] = await Promise.all([1, 2].map(() => call('POST', `/admin/customers/${f.customerId}/wallet`, { token: admin, body })));
    assert.deepEqual([a.body.applied, b.body.applied].sort(), [false, true]);
    const after = (await db.query('SELECT wallet_balance FROM customers WHERE user_id = $1', [f.customerId])).rows[0].wallet_balance;
    assert.equal(after - before, 5000);
  });

  test('riders: bad phone 400, taken phone 409, unknown or repeated customers 400', async () => {
    assert.equal((await call('POST', '/admin/riders', { token: admin, body: { name: 'Ravi', phone: '123' } })).status, 400);
    assert.equal((await call('POST', '/admin/riders', { token: admin, body: { name: 'Ravi', phone: '9100000099' } })).status, 409);
    assert.equal((await call('PUT', `/admin/riders/${f.riderId}/route`, { token: admin, body: { customer_ids: [f.customerId, f.customerId] } })).status, 400);
    const unknown = await call('PUT', `/admin/riders/${f.riderId}/route`, { token: admin, body: { customer_ids: [f.customerId, 4242] } });
    assert.equal(unknown.status, 400);
    assert.deepEqual(unknown.body.error.details.unknown, [4242]);
    assert.equal((await call('PUT', '/admin/riders/99999/route', { token: admin, body: { customer_ids: [] } })).status, 404);
    assert.equal((await call('PUT', `/admin/riders/${f.riderId}/route`, { token: admin, body: { customer_ids: [f.customerId] } })).status, 200);
  });

  test('settings: bad times, lockout after cutoff, and empty body are 400 and change nothing', async () => {
    for (const b of [{}, { orderCutoff: '25:00' }, { riderLockout: '7am' }, { lowBalanceDays: 0 }, { lowBalanceDays: 99 },
      { orderCutoff: '06:00' }, { riderLockout: '21:00' }, { orderCutoff: '20:00', lowBalanceDays: 'two' }]) {
      // eslint-disable-next-line no-await-in-loop
      assert.equal((await call('PUT', '/admin/settings', { token: admin, body: b })).status, 400, JSON.stringify(b));
    }
    const s = await call('GET', '/admin/settings', { token: admin });
    assert.equal(s.body.orderCutoff, '20:00');
    assert.equal(s.body.riderLockout, '07:00');
  });

  test('offers: bad dates, percent over 100 and unknown id are refused', async () => {
    const good = { name: 'Diwali bonus', type: 'recharge_bonus', value: 5000, usage_limit: 1, starts_at: day(1), min_amount: 100000 };
    assert.equal((await call('POST', '/admin/offers', { token: admin, body: { ...good, ends_at: day(0) } })).status, 400);
    assert.equal((await call('POST', '/admin/offers', { token: admin, body: { ...good, starts_at: '2026-02-31' } })).status, 400);
    assert.equal((await call('POST', '/admin/offers', { token: admin, body: { ...good, is_percent: true, value: 150 } })).status, 400);
    assert.equal((await call('POST', '/admin/offers', { token: admin, body: { ...good, usage_limit: 0 } })).status, 400);
    assert.equal((await call('POST', '/admin/offers', { token: admin, body: good })).status, 201);
    assert.equal((await call('PATCH', '/admin/offers/99999', { token: admin, body: { is_active: false } })).status, 404);
  });

  test('reports and demand reject bad dates; CSV cells are escaped', async () => {
    assert.equal((await call('GET', `/admin/reports/daily?from=${day(0)}&to=${day(-3)}`, { token: admin })).status, 400);
    assert.equal((await call('GET', '/admin/reports/daily?from=2026-99-01', { token: admin })).status, 400);
    assert.equal((await call('GET', '/admin/demand?date=tomorrow', { token: admin })).status, 400);
    assert.equal((await call('GET', '/admin/status?date=2026-13-01', { token: admin })).status, 400);
    const csv = await call('GET', `/admin/demand?date=${day(5)}&format=csv`, { token: admin });
    assert.equal(csv.status, 200);
    assert.match(csv.text, /^product,unit,quantity,customers/);
  });
});

describe('rider', () => {
  test('mark: a non-numeric stop id is 400, a stop that is not theirs is refused', async () => {
    assert.equal((await call('POST', '/rider/stops/abc/mark', { token: rider, body: { type: 'delivered', lat: 12.9, lng: 77.6 } })).status, 400);
    const r = await call('POST', '/rider/stops/99999/mark', { token: rider, body: { type: 'delivered', lat: 12.9, lng: 77.6 } });
    assert.ok(r.status >= 400 && r.status < 500);
  });

  test('sync: not an array is 400, empty is fine, junk actions come back invalid one by one', async () => {
    assert.equal((await call('POST', '/rider/sync', { token: rider, body: { actions: 'x' } })).status, 400);
    assert.deepEqual((await call('POST', '/rider/sync', { token: rider, body: { actions: [] } })).body.results, []);
    const r = await call('POST', '/rider/sync', {
      token: rider,
      body: { actions: [null, 5, { client_action_id: 'short' }, { client_action_id: 'abcdefgh-1', delivery_id: 1, type: 'delivered', lat: 500, lng: 1 }] },
    });
    assert.equal(r.status, 200);
    assert.deepEqual(r.body.results.map((x) => x.code), ['invalid', 'invalid', 'invalid', 'invalid']);
  });

  test('reorder: repeated ids or stops not on today\'s route are 400', async () => {
    assert.equal((await call('PUT', '/rider/route/order', { token: rider, body: { delivery_ids: [1, 1] } })).status, 400);
    assert.equal((await call('PUT', '/rider/route/order', { token: rider, body: { delivery_ids: [987654] } })).status, 400);
  });
});

describe('payments', () => {
  test('recharge amount out of range is 400; no keys is a clear 503', async () => {
    assert.equal((await call('GET', '/payments/recharge/preview?amount=50', { token: consumer })).status, 400);
    assert.equal((await call('GET', '/payments/recharge/preview?amount=abc', { token: consumer })).status, 400);
    assert.equal((await call('GET', '/payments/recharge/preview?amount=200000', { token: consumer })).status, 200);
    const r = await call('POST', '/payments/recharge/order', { token: consumer, body: { amount: 200000 } });
    assert.equal(r.status, 503);
    assert.equal(r.body.error.code, 'payments_unconfigured');
  });

  test('verify with missing fields or an unknown order is 400', async () => {
    assert.equal((await call('POST', '/payments/recharge/verify', { token: consumer, body: {} })).status, 400);
    const r = await call('POST', '/payments/recharge/verify', {
      token: consumer, body: { razorpay_order_id: 'order_x', razorpay_payment_id: 'pay_x', razorpay_signature: 'sig' },
    });
    assert.equal(r.status, 400);
  });

  test('a webhook without a valid signature is refused', async () => {
    const r = await call('POST', '/payments/webhook', { body: { event: 'payment.captured' }, headers: { 'x-razorpay-signature': 'nope' } });
    assert.equal(r.status, 400);
  });
});

describe('complaints and cash (HTTP)', () => {
  const PNG = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0x0d]).toString('base64');
  let deliveryId;
  before(async () => {
    const { rows: [d] } = await db.query(
      `INSERT INTO deliveries (delivery_date, customer_id, rider_id, status, amount) VALUES ($1, $2, $3, 'delivered', 3500)
       ON CONFLICT (delivery_date, customer_id) DO UPDATE SET status = 'delivered', amount = 3500 RETURNING id`,
      [day(-1), f.customerId, f.riderId],
    );
    deliveryId = d.id;
  });

  test('roles: only the customer raises, only admin resolves', async () => {
    assert.equal((await call('POST', '/me/complaints', { token: rider, body: {} })).status, 403);
    assert.equal((await call('GET', '/admin/complaints', { token: consumer })).status, 403);
    assert.equal((await call('POST', '/admin/complaints/1/resolve', { token: consumer, body: { action: 'resolve' } })).status, 403);
  });

  test('raise with a photo, see it, admin resolves with a refund once', async () => {
    const list = await call('GET', '/me/complaints/deliveries', { token: consumer });
    assert.ok(list.body.deliveries.some((d) => d.id === deliveryId));
    assert.equal((await call('POST', '/me/complaints', { token: consumer, body: { delivery_id: deliveryId, type: 'leaked' } })).status, 400);
    assert.equal((await call('POST', '/me/complaints', { token: consumer, body: { delivery_id: deliveryId, type: 'leaked', photo: 'aGVsbG8=' } })).status, 400);
    const r = await call('POST', '/me/complaints', { token: consumer, body: { delivery_id: deliveryId, type: 'leaked', photo: PNG } });
    assert.equal(r.status, 201);
    assert.equal((await call('POST', '/me/complaints', { token: consumer, body: { delivery_id: deliveryId, type: 'missed' } })).status, 409);

    const photo = await fetch(`${base}/admin/complaints/${r.body.id}/photo`, { headers: { authorization: `Bearer ${admin}` } });
    assert.equal(photo.status, 200);
    assert.equal(photo.headers.get('content-type'), 'image/png');
    assert.equal((await call('GET', '/admin/complaints/99999/photo', { token: admin })).status, 404);

    const queue = await call('GET', '/admin/complaints', { token: admin });
    assert.equal(queue.body[0].id, r.body.id);
    assert.equal(queue.body[0].delivery_amount, 3500);

    const bal = async () => (await db.query('SELECT wallet_balance FROM customers WHERE user_id = $1', [f.customerId])).rows[0].wallet_balance;
    const before = await bal();
    const body = { action: 'resolve', refund: 35, note: 'Sorry' };
    const [a, b] = await Promise.all([1, 2].map(() => call('POST', `/admin/complaints/${r.body.id}/resolve`, { token: admin, body })));
    assert.deepEqual([a.status, b.status], [200, 200]);
    assert.equal(await bal() - before, 3500);
    assert.equal((await call('POST', `/admin/complaints/${r.body.id}/resolve`, { token: admin, body: { action: 'reject', note: 'Not valid' } })).status, 409);
    assert.equal((await call('POST', '/admin/complaints/abc/resolve', { token: admin, body })).status, 400);
    assert.equal((await call('GET', '/me/complaints', { token: consumer })).body[0].status, 'resolved');
  });

  test('payment mode: bad value 400, unknown customer 404, cash report shows COD customers', async () => {
    assert.equal((await call('PUT', `/admin/customers/${f.customerId}/payment-mode`, { token: admin, body: { payment_mode: 'card' } })).status, 400);
    assert.equal((await call('PUT', '/admin/customers/99999/payment-mode', { token: admin, body: { payment_mode: 'cod' } })).status, 404);
    const r = await call('PUT', `/admin/customers/${f.customerId}/payment-mode`, { token: admin, body: { payment_mode: 'cod' } });
    assert.equal(r.body.payment_mode, 'cod');
    assert.equal((await call('GET', '/admin/cash?date=2026-02-30', { token: admin })).status, 400);
    const cash = await call('GET', `/admin/cash?date=${day(-1)}`, { token: admin });
    assert.equal(cash.status, 200);
    assert.ok(cash.body.stops.some((s) => s.customer_id === f.customerId));
    await call('PUT', `/admin/customers/${f.customerId}/payment-mode`, { token: admin, body: { payment_mode: 'wallet' } });
  });
});
