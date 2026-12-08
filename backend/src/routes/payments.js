const express = require('express');
const db = require('../db');
const config = require('../config');
const { ah, badRequest, AppError } = require('../lib/errors');
const { requireAuth } = require('../middleware/auth');
const razorpay = require('../lib/razorpay');
const { rechargeBonusPreview, creditPayment } = require('../services/payments');

const router = express.Router();

// Keys can be blank or a placeholder until Razorpay KYC is done. Everything
// else in the app works without them; only creating a recharge order needs them.
const paymentsConfigured = () => /^rzp_(test|live)_/.test(config.razorpay.keyId) && config.razorpay.keySecret.length > 8;
const MIN_RECHARGE = 10000;      // ₹100
const MAX_RECHARGE = 10000000;   // ₹1,00,000

function parseAmount(v) {
  const amount = Number(v);
  if (!Number.isInteger(amount) || amount < MIN_RECHARGE || amount > MAX_RECHARGE) {
    throw badRequest('amount is in paise, between 10000 (₹100) and 10000000 (₹1,00,000)');
  }
  return amount;
}

// Shown before payment: how much bonus this recharge earns.
router.get('/status', (_req, res) => res.json({ enabled: paymentsConfigured() }));

router.get('/recharge/preview', requireAuth('consumer'), ah(async (req, res) => {
  const amount = parseAmount(req.query.amount);
  const best = await rechargeBonusPreview(db, req.user.id, amount);
  res.json({
    amount,
    bonus: best ? best.bonus : 0,
    offer: best ? { id: best.offer.id, name: best.offer.name } : null,
    youGet: amount + (best ? best.bonus : 0),
  });
}));

router.post('/recharge/order', requireAuth('consumer'), ah(async (req, res) => {
  if (!paymentsConfigured()) {
    throw new AppError(503, 'payments_unconfigured', 'Online recharge is not available yet. Razorpay test keys are not set on the server.');
  }
  const amount = parseAmount(req.body.amount);
  const best = await rechargeBonusPreview(db, req.user.id, amount);
  const order = await razorpay.createOrder(
    { amount, receipt: `cust${req.user.id}-${Date.now()}`, notes: { customer_id: String(req.user.id) } },
    config.razorpay,
  );
  await db.query(
    'INSERT INTO payments (customer_id, razorpay_order_id, amount, bonus, offer_id) VALUES ($1, $2, $3, $4, $5)',
    [req.user.id, order.id, amount, best ? best.bonus : 0, best ? best.offer.id : null],
  );
  // The app needs only the public key id, never the secret.
  res.status(201).json({
    keyId: config.razorpay.keyId,
    orderId: order.id,
    amount,
    currency: 'INR',
    bonus: best ? best.bonus : 0,
    offer: best ? { id: best.offer.id, name: best.offer.name } : null,
  });
}));

// Checkout success callback from the app.
router.post('/recharge/verify', requireAuth('consumer'), ah(async (req, res) => {
  const { razorpay_order_id: orderId, razorpay_payment_id: paymentId, razorpay_signature: signature } = req.body;
  if (![orderId, paymentId, signature].every((x) => typeof x === 'string' && x.length > 0 && x.length <= 200)) throw badRequest('razorpay_order_id, razorpay_payment_id and razorpay_signature are required');
  const { rows: [pay] } = await db.query('SELECT customer_id FROM payments WHERE razorpay_order_id = $1', [orderId]);
  if (!pay || pay.customer_id !== req.user.id) throw badRequest('Unknown order');
  if (!razorpay.verifyPaymentSignature({ orderId, paymentId, signature }, config.razorpay.keySecret)) {
    await db.query(`UPDATE payments SET status = 'failed' WHERE razorpay_order_id = $1 AND status = 'created'`, [orderId]);
    throw new AppError(400, 'bad_signature', 'Payment could not be verified');
  }
  const result = await creditPayment(orderId, paymentId);
  const { rows: [c] } = await db.query('SELECT wallet_balance FROM customers WHERE user_id = $1', [req.user.id]);
  res.json({ ok: true, alreadyCredited: Boolean(result.duplicate), balance: c.wallet_balance, bonus: result.payment.bonus });
}));

// Razorpay webhook (configure event payment.captured). No auth header: the signature is the auth.
router.post('/webhook', ah(async (req, res) => {
  const sig = req.headers['x-razorpay-signature'];
  if (!config.razorpay.webhookSecret || !razorpay.verifyWebhookSignature(req.rawBody || '', sig, config.razorpay.webhookSecret)) {
    throw new AppError(400, 'bad_signature', 'Invalid webhook signature');
  }
  const event = req.body || {};
  if (event.event === 'payment.captured' || event.event === 'order.paid') {
    const p = event.payload && event.payload.payment && event.payload.payment.entity;
    if (!p || typeof p.order_id !== 'string' || typeof p.id !== 'string') throw badRequest('Webhook payload has no payment entity');
    const r = await creditPayment(p.order_id, p.id);
    // Unknown order: answer 200 so Razorpay stops retrying an order that isn't ours.
    return res.json({ ok: true, credited: Boolean(r.ok && !r.duplicate), code: r.code });
  }
  return res.json({ ok: true, ignored: event.event || null });
}));

module.exports = router;
