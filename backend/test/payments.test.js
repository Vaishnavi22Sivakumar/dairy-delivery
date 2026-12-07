const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { db, resetDb, fixture } = require('./helpers/db');
const razorpay = require('../src/lib/razorpay');
const { creditPayment, rechargeBonusPreview } = require('../src/services/payments');

let f;
before(async () => {
  await resetDb();
  f = await fixture({ balance: 0 });
  await db.query(`INSERT INTO offers (name, type, value, min_amount, usage_limit, starts_at)
                  VALUES ('₹100 on ₹2,000', 'recharge_bonus', 10000, 200000, 1, '2020-01-01')`);
});
after(() => db.pool.end());

const balance = async () => (await db.query('SELECT wallet_balance FROM customers WHERE user_id = $1', [f.customerId])).rows[0].wallet_balance;

test('signature check accepts the right HMAC and rejects a tampered one', () => {
  const secret = 'test_secret';
  const signature = razorpay.hmac(secret, 'order_1|pay_1');
  assert.equal(razorpay.verifyPaymentSignature({ orderId: 'order_1', paymentId: 'pay_1', signature }, secret), true);
  assert.equal(razorpay.verifyPaymentSignature({ orderId: 'order_1', paymentId: 'pay_2', signature }, secret), false);
  assert.equal(razorpay.verifyPaymentSignature({ orderId: 'order_1', paymentId: 'pay_1', signature: 'x' }, secret), false);
});

test('webhook signature is checked against the raw body', () => {
  const body = Buffer.from('{"event":"payment.captured"}');
  const sig = razorpay.hmac('wh', body);
  assert.equal(razorpay.verifyWebhookSignature(body, sig, 'wh'), true);
  assert.equal(razorpay.verifyWebhookSignature(Buffer.from('{}'), sig, 'wh'), false);
});

test('bonus preview is calculated on the server', async () => {
  assert.equal((await rechargeBonusPreview(db, f.customerId, 200000)).bonus, 10000);
  assert.equal(await rechargeBonusPreview(db, f.customerId, 100000), null);
});

test('callback + webhook + retries credit the wallet and the bonus exactly once', async () => {
  await db.query(`INSERT INTO payments (customer_id, razorpay_order_id, amount, bonus, offer_id) VALUES ($1, 'order_A', 200000, 10000, 1)`, [f.customerId]);
  const results = await Promise.all([creditPayment('order_A', 'pay_A'), creditPayment('order_A', 'pay_A'), creditPayment('order_A', 'pay_A')]);
  assert.equal(results.filter((r) => !r.duplicate).length, 1);
  assert.equal(await balance(), 210000);
});

test('the one-time bonus is not given on a second recharge', async () => {
  await db.query(`INSERT INTO payments (customer_id, razorpay_order_id, amount, bonus, offer_id) VALUES ($1, 'order_B', 200000, 10000, 1)`, [f.customerId]);
  await creditPayment('order_B', 'pay_B');
  assert.equal(await balance(), 410000);
});
