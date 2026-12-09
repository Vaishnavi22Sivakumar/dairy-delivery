// Razorpay: server-side verification, webhook, and exactly-once credit.
// Razorpay's REST API is replaced with an in-memory fake (see `gateway`), so
// these tests decide what "Razorpay says" and check what the server does.
process.env.RAZORPAY_KEY_ID = 'rzp_test_fakekey123';
process.env.RAZORPAY_KEY_SECRET = 'fake_key_secret_for_tests';
process.env.RAZORPAY_WEBHOOK_SECRET = 'fake_webhook_secret';

const { test, before, after, beforeEach, describe } = require('node:test');
const assert = require('node:assert/strict');
const { db, resetDb, fixture } = require('./helpers/db');
const razorpay = require('../src/lib/razorpay');
const payments = require('../src/services/payments');
const { createApp } = require('../src/app');
const { signToken } = require('../src/middleware/auth');

const SECRET = process.env.RAZORPAY_KEY_SECRET;
const WH = process.env.RAZORPAY_WEBHOOK_SECRET;

// ---- Fake Razorpay -------------------------------------------------------
const gateway = { orders: {}, payments: {}, calls: [], down: false, seq: 0 };
function resetGateway() { Object.assign(gateway, { orders: {}, payments: {}, calls: [], down: false }); }
const down = () => { if (gateway.down) throw new razorpay.GatewayError('Razorpay not reachable: TimeoutError', 0); };
razorpay.createOrder = async ({ amount }) => {
  down();
  gateway.seq += 1;
  const id = `order_T${String(gateway.seq).padStart(8, '0')}`;
  gateway.orders[id] = { id, amount, status: 'created' };
  return gateway.orders[id];
};
razorpay.fetchOrderPayments = async (orderId) => {
  down();
  gateway.calls.push(['list', orderId]);
  return Object.values(gateway.payments).filter((p) => p.order_id === orderId);
};
razorpay.fetchPayment = async (id) => { down(); return gateway.payments[id]; };
razorpay.capturePayment = async (id, amount) => {
  down();
  gateway.calls.push(['capture', id]);
  const p = gateway.payments[id];
  if (p.status !== 'authorized') throw new razorpay.GatewayError('already captured', 400);
  if (amount !== p.amount) throw new razorpay.GatewayError('amount mismatch', 400);
  p.status = 'captured';
  return p;
};
/** Simulate the customer paying in Checkout. */
function attempt(orderId, status, { amount, id } = {}) {
  gateway.seq += 1;
  const pid = id || `pay_T${String(gateway.seq).padStart(8, '0')}`;
  gateway.payments[pid] = {
    id: pid, order_id: orderId, status, amount: amount ?? gateway.orders[orderId].amount, currency: 'INR', method: 'upi',
    created_at: Math.floor(Date.now() / 1000) + gateway.seq,
    error_description: status === 'failed' ? 'Payment was declined by the bank' : null,
  };
  return gateway.payments[pid];
}

// ---- HTTP helpers ----------------------------------------------------------
let server; let base; let f; let token; let otherToken;
async function call(method, path, { body, headers = {}, raw, auth = token } = {}) {
  const h = { ...headers };
  if (auth) h.authorization = `Bearer ${auth}`;
  if (body !== undefined || raw !== undefined) h['content-type'] = 'application/json';
  const res = await fetch(base + path, { method, headers: h, body: raw ?? (body !== undefined ? JSON.stringify(body) : undefined) });
  return { status: res.status, body: await res.json().catch(() => null) };
}
const balance = async () => (await db.query('SELECT wallet_balance FROM customers WHERE user_id = $1', [f.customerId])).rows[0].wallet_balance;
const credits = async (orderId) => (await db.query(`SELECT COUNT(*)::int AS n FROM wallet_transactions WHERE idempotency_key = $1`, [`razorpay:${orderId}`])).rows[0].n;
const newOrder = async (amount = 50000) => {
  const r = await call('POST', '/payments/recharge/order', { body: { amount } });
  assert.equal(r.status, 201, JSON.stringify(r.body));
  return r.body.orderId;
};
const checkoutSuccess = (orderId, paymentId) => ({
  razorpay_order_id: orderId, razorpay_payment_id: paymentId, razorpay_signature: razorpay.hmac(SECRET, `${orderId}|${paymentId}`),
});
function webhook(event, payment, { eventId, sign = true } = {}) {
  const raw = JSON.stringify({ event, payload: { payment: { entity: payment } } });
  return call('POST', '/payments/webhook', {
    raw, auth: null,
    headers: { 'x-razorpay-signature': sign ? razorpay.hmac(WH, raw) : 'bad', ...(eventId ? { 'x-razorpay-event-id': eventId } : {}) },
  });
}

before(async () => {
  await resetDb();
  f = await fixture({ balance: 0 });
  const { rows: [other] } = await db.query(`INSERT INTO users (phone, name, role) VALUES ('9100000098', 'Other', 'consumer') RETURNING id`);
  await db.query('INSERT INTO customers (user_id, wallet_balance) VALUES ($1, 0)', [other.id]);
  token = signToken({ id: f.customerId, role: 'consumer' });
  otherToken = signToken({ id: other.id, role: 'consumer' });
  await db.query(`INSERT INTO offers (name, type, value, min_amount, usage_limit, starts_at)
                  VALUES ('₹100 on ₹2,000', 'recharge_bonus', 10000, 200000, 1, '2020-01-01')`);
  server = createApp().listen(0);
  base = `http://127.0.0.1:${server.address().port}`;
});
after(async () => { server.close(); await db.pool.end(); });
beforeEach(resetGateway);

// ---- Signatures -------------------------------------------------------------
describe('signatures', () => {
  test('checkout signature: right HMAC accepted, tampered rejected', () => {
    const signature = razorpay.hmac('s', 'order_1|pay_1');
    assert.equal(razorpay.verifyPaymentSignature({ orderId: 'order_1', paymentId: 'pay_1', signature }, 's'), true);
    assert.equal(razorpay.verifyPaymentSignature({ orderId: 'order_1', paymentId: 'pay_2', signature }, 's'), false);
    assert.equal(razorpay.verifyPaymentSignature({ orderId: 'order_1', paymentId: 'pay_1', signature: 'x' }, 's'), false);
    assert.equal(razorpay.verifyPaymentSignature({ orderId: 'order_1', paymentId: 'pay_1', signature }, 'other'), false);
  });

  test('webhook signature is checked against the raw body', () => {
    const body = Buffer.from('{"event":"payment.captured"}');
    const sig = razorpay.hmac('wh', body);
    assert.equal(razorpay.verifyWebhookSignature(body, sig, 'wh'), true);
    assert.equal(razorpay.verifyWebhookSignature(Buffer.from('{}'), sig, 'wh'), false);
  });
});

// ---- Verification never trusts the app -------------------------------------
describe('server-side verification', () => {
  test('a valid signature alone does not credit: Razorpay must say captured', async () => {
    const orderId = await newOrder();
    const p = attempt(orderId, 'created'); // e.g. UPI approval still pending
    const r = await call('POST', '/payments/recharge/verify', { body: checkoutSuccess(orderId, p.id) });
    assert.equal(r.status, 200);
    assert.equal(r.body.status, 'pending');
    assert.equal(await credits(orderId), 0);
    gateway.payments[p.id].status = 'captured';
    const s = await call('GET', `/payments/recharge/${orderId}/status`);
    assert.equal(s.body.status, 'success');
    assert.equal(await credits(orderId), 1);
  });

  test('a forged signature is refused and the order is not failed by it', async () => {
    const orderId = await newOrder();
    const r = await call('POST', '/payments/recharge/verify', {
      body: { razorpay_order_id: orderId, razorpay_payment_id: 'pay_fake', razorpay_signature: 'deadbeef' },
    });
    assert.equal(r.status, 400);
    assert.equal(r.body.error.code, 'bad_signature');
    assert.equal((await payments.getPayment(orderId)).status, 'created');
  });

  test('the app claiming success for a payment Razorpay never captured credits nothing', async () => {
    const orderId = await newOrder();
    // Correctly signed ids (as if the secret leaked), but no payment exists at Razorpay.
    const r = await call('POST', '/payments/recharge/verify', { body: checkoutSuccess(orderId, 'pay_ghost000001') });
    assert.equal(r.body.status, 'failed');
    assert.equal(r.body.detail, 'cancelled');
    assert.equal(await credits(orderId), 0);
  });

  test('a captured payment for a different amount is never credited', async () => {
    const orderId = await newOrder(50000);
    attempt(orderId, 'captured', { amount: 100 });
    const s = await call('GET', `/payments/recharge/${orderId}/status`);
    assert.equal(s.body.status, 'failed');
    assert.equal(await credits(orderId), 0);
  });

  test('an authorized (not auto-captured) payment is captured by the server, then credited', async () => {
    const orderId = await newOrder();
    const p = attempt(orderId, 'authorized');
    const r = await call('POST', '/payments/recharge/verify', { body: checkoutSuccess(orderId, p.id) });
    assert.equal(r.body.status, 'success');
    assert.equal(gateway.payments[p.id].status, 'captured');
    assert.equal(await credits(orderId), 1);
  });

  test("a customer can't see or verify someone else's order", async () => {
    const orderId = await newOrder();
    assert.equal((await call('GET', `/payments/recharge/${orderId}/status`, { auth: otherToken })).status, 404);
    assert.equal((await call('POST', `/payments/recharge/${orderId}/ack`, { auth: otherToken })).status, 404);
    assert.equal((await call('GET', '/payments/recharge/order_bad!/status')).status, 400);
  });
});

// ---- Exactly-once credit ------------------------------------------------------
describe('idempotency', () => {
  test('verify + status polls + webhook retries, all at once, credit exactly once', async () => {
    const before0 = await balance();
    const orderId = await newOrder(50000);
    const p = attempt(orderId, 'captured');
    await Promise.all([
      call('POST', '/payments/recharge/verify', { body: checkoutSuccess(orderId, p.id) }),
      call('POST', '/payments/recharge/verify', { body: checkoutSuccess(orderId, p.id) }),
      call('GET', `/payments/recharge/${orderId}/status`),
      webhook('payment.captured', p, { eventId: 'evt_1' }),
      webhook('payment.captured', p, { eventId: 'evt_1' }),
      webhook('order.paid', p, { eventId: 'evt_2' }),
      payments.creditPayment(orderId, p),
    ]);
    assert.equal(await credits(orderId), 1);
    assert.equal(await balance(), before0 + 50000);
  });

  test('the one-time ₹100 bonus is given once, even across two recharges', async () => {
    const start = await balance();
    const a = await newOrder(200000);
    const pa = attempt(a, 'captured');
    await Promise.all([payments.creditPayment(a, pa), payments.creditPayment(a, pa)]);
    const b = await newOrder(200000);
    await payments.creditPayment(b, attempt(b, 'captured'));
    assert.equal(await balance(), start + 200000 + 10000 + 200000);
  });
});

// ---- Edge cases ---------------------------------------------------------------
describe('edge cases', () => {
  test('app killed mid-payment: the webhook credits, and the next launch shows the success', async () => {
    const orderId = await newOrder();
    const pending = await call('GET', '/payments/recharge/pending');
    assert.equal(pending.body.payment.orderId, orderId);
    assert.equal(pending.body.payment.status, 'pending');

    // The app is gone. Razorpay captures and calls the webhook.
    const p = attempt(orderId, 'captured');
    const w = await webhook('payment.captured', p, { eventId: 'evt_killed' });
    assert.equal(w.body.credited, true);

    // Next launch: still unacknowledged, so the status screen opens and shows success.
    const launch = await call('GET', '/payments/recharge/pending');
    assert.equal(launch.body.payment.orderId, orderId);
    assert.equal(launch.body.payment.status, 'success');
    assert.equal((await call('POST', `/payments/recharge/${orderId}/ack`)).status, 200);
    const after = (await call('GET', '/payments/recharge/pending')).body.payment;
    assert.notEqual(after && after.orderId, orderId);
  });

  test('app killed mid-payment with no webhook: polling on launch asks Razorpay and credits', async () => {
    const orderId = await newOrder();
    attempt(orderId, 'captured');
    const s = await call('GET', `/payments/recharge/${orderId}/status`);
    assert.equal(s.body.status, 'success');
    assert.equal(await credits(orderId), 1);
    await call('POST', `/payments/recharge/${orderId}/ack`);
  });

  test('back press out of Checkout with no attempt: cancelled, nothing charged', async () => {
    const orderId = await newOrder();
    const s = await call('GET', `/payments/recharge/${orderId}/status`);
    assert.equal(s.body.status, 'failed');
    assert.equal(s.body.detail, 'cancelled');
    await call('POST', `/payments/recharge/${orderId}/ack`);
  });

  test('back press while a UPI request is still open stays pending, not cancelled', async () => {
    const orderId = await newOrder();
    attempt(orderId, 'created');
    const s = await call('GET', `/payments/recharge/${orderId}/status`);
    assert.equal(s.body.status, 'pending');
    // A pending payment can't be acknowledged: it comes back on the next launch.
    assert.equal((await call('POST', `/payments/recharge/${orderId}/ack`)).status, 409);
  });

  test('late webhook after the app already showed "failed": credited, and shown again on launch', async () => {
    const orderId = await newOrder();
    attempt(orderId, 'failed');
    const s = await call('GET', `/payments/recharge/${orderId}/status`);
    assert.equal(s.body.status, 'failed');
    assert.equal(s.body.reason, 'Payment was declined by the bank');
    await call('POST', `/payments/recharge/${orderId}/ack`);

    // A retry on the same order goes through later; the webhook arrives late.
    const p2 = attempt(orderId, 'captured');
    await webhook('payment.captured', p2, { eventId: 'evt_late' });
    assert.equal(await credits(orderId), 1);
    const launch = await call('GET', '/payments/recharge/pending');
    assert.equal(launch.body.payment.orderId, orderId);
    assert.equal(launch.body.payment.status, 'success');
    await call('POST', `/payments/recharge/${orderId}/ack`);
  });

  test('network loss at return: Razorpay unreachable keeps the order pending, then it settles', async () => {
    const orderId = await newOrder();
    attempt(orderId, 'captured');
    gateway.down = true;
    const s = await call('GET', `/payments/recharge/${orderId}/status`);
    assert.equal(s.body.status, 'pending');
    assert.equal(s.body.gatewayUnreachable, true);
    assert.equal(await credits(orderId), 0);
    gateway.down = false;
    await db.query('UPDATE payments SET last_checked_at = NULL WHERE razorpay_order_id = $1', [orderId]);
    assert.equal((await call('GET', `/payments/recharge/${orderId}/status`)).body.status, 'success');
    await call('POST', `/payments/recharge/${orderId}/ack`);
  });

  test('payment.failed webhook marks the order failed; a payment that never starts expires', async () => {
    const orderId = await newOrder();
    const p = attempt(orderId, 'failed');
    await webhook('payment.failed', p, { eventId: 'evt_fail' });
    assert.equal((await payments.getPayment(orderId)).status, 'failed');

    const old = await newOrder();
    await db.query(`UPDATE payments SET created_at = now() - interval '30 minutes' WHERE razorpay_order_id = $1`, [old]);
    const r = await payments.reconcile(old, { force: true });
    assert.equal(r.row.status, 'expired');
  });

  test('webhook: bad signature refused, unknown order acknowledged, duplicate event skipped', async () => {
    const orderId = await newOrder();
    const p = attempt(orderId, 'captured');
    assert.equal((await webhook('payment.captured', p, { sign: false })).status, 400);
    assert.equal(await credits(orderId), 0);
    const unknown = await webhook('payment.captured', { ...p, order_id: 'order_NOTOURS0001' });
    assert.equal(unknown.status, 200);
    assert.equal((await webhook('payment.captured', p, { eventId: 'evt_dup' })).body.credited, true);
    assert.equal((await webhook('payment.captured', p, { eventId: 'evt_dup' })).body.duplicate, true);
  });

  test('gateway down when creating an order: clear 502, no order saved', async () => {
    gateway.down = true;
    const r = await call('POST', '/payments/recharge/order', { body: { amount: 50000 } });
    assert.equal(r.status, 502);
    assert.equal(r.body.error.code, 'gateway_unavailable');
  });
});

describe('admin view', () => {
  test('admin sees each order with its credit count and delivered webhooks', async () => {
    const { rows: [a] } = await db.query(`INSERT INTO users (phone, name, role) VALUES ('9000000097', 'Admin', 'admin') RETURNING id, role`);
    const orderId = await newOrder();
    const p = attempt(orderId, 'captured');
    await webhook('payment.captured', p, { eventId: 'evt_admin1' });
    await call('POST', '/payments/recharge/verify', { body: checkoutSuccess(orderId, p.id) });
    const r = await call('GET', '/admin/payments', { auth: signToken(a) });
    assert.equal(r.status, 200);
    const row = r.body.find((x) => x.orderId === orderId);
    assert.equal(row.status, 'paid');
    assert.equal(row.credits, 1);
    assert.deepEqual(row.webhooks, ['payment.captured']);
    assert.equal((await call('GET', '/admin/payments')).status, 403);
  });
});
