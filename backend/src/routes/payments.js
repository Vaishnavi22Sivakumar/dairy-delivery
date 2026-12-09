const express = require('express');
const db = require('../db');
const config = require('../config');
const { ah, badRequest, AppError } = require('../lib/errors');
const { requireAuth } = require('../middleware/auth');
const razorpay = require('../lib/razorpay');
const payments = require('../services/payments');

const { rechargeBonusPreview } = payments;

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
  let order;
  try {
    order = await razorpay.createOrder(
      { amount, receipt: `cust${req.user.id}-${Date.now()}`, notes: { customer_id: String(req.user.id) } },
      config.razorpay,
    );
  } catch (e) {
    console.warn(`[payments] create order: ${e.message}`);
    throw new AppError(502, 'gateway_unavailable', 'Could not reach the payment gateway. No money was taken. Please try again.');
  }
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

const ORDER_ID = /^order_[A-Za-z0-9]{6,40}$/;

/** Load the caller's own order or 404. */
async function ownOrder(req, orderId) {
  if (typeof orderId !== 'string' || !ORDER_ID.test(orderId)) throw badRequest('Invalid order id');
  const row = await payments.getPayment(orderId);
  if (!row || row.customer_id !== req.user.id) throw new AppError(404, 'not_found', 'Unknown order');
  return row;
}

async function statusResponse(req, result) {
  const { rows: [c] } = await db.query('SELECT wallet_balance FROM customers WHERE user_id = $1', [req.user.id]);
  return payments.publicStatus(result.row, { balance: c.wallet_balance, gatewayUnreachable: Boolean(result.gatewayError) });
}

// Checkout reported success. The signature proves the ids came from Razorpay
// for this order, but we still credit only what Razorpay's API says was
// captured (reconcile), so a forged or replayed callback can't add money.
router.post('/recharge/verify', requireAuth('consumer'), ah(async (req, res) => {
  const { razorpay_order_id: orderId, razorpay_payment_id: paymentId, razorpay_signature: signature } = req.body || {};
  if (![orderId, paymentId, signature].every((x) => typeof x === 'string' && x.length > 0 && x.length <= 200)) throw badRequest('razorpay_order_id, razorpay_payment_id and razorpay_signature are required');
  await ownOrder(req, orderId);
  if (!razorpay.verifyPaymentSignature({ orderId, paymentId, signature }, config.razorpay.keySecret)) {
    // Don't fail the order: a bad callback says nothing about the real payment.
    throw new AppError(400, 'bad_signature', 'Payment could not be verified');
  }
  const result = await payments.reconcile(orderId, { checkoutClosed: true, force: true });
  res.json(await statusResponse(req, result));
}));

// The real status of one order, settled with Razorpay. The app polls this from
// the payment status screen (after Checkout closes for any reason, and on launch).
router.get('/recharge/:orderId/status', requireAuth('consumer'), ah(async (req, res) => {
  await ownOrder(req, req.params.orderId);
  const result = await payments.reconcile(req.params.orderId, { checkoutClosed: true });
  res.json(await statusResponse(req, result));
}));

// The order whose result the user hasn't seen yet (app killed mid-payment,
// or a late webhook changed a result they already saw). Asked on app launch.
router.get('/recharge/pending', requireAuth('consumer'), ah(async (req, res) => {
  const { rows: [row] } = await db.query(
    `SELECT * FROM payments
     WHERE customer_id = $1 AND acknowledged_at IS NULL AND created_at > now() - interval '24 hours'
     ORDER BY created_at DESC LIMIT 1`, [req.user.id],
  );
  res.json({ payment: row ? payments.publicStatus(row) : null });
}));

// The app showed the final result. Only a final result can be acknowledged,
// so a pending payment keeps coming back on launch until it settles.
router.post('/recharge/:orderId/ack', requireAuth('consumer'), ah(async (req, res) => {
  const row = await ownOrder(req, req.params.orderId);
  if (row.status === 'created') throw new AppError(409, 'still_pending', 'The payment is still being confirmed');
  await db.query('UPDATE payments SET acknowledged_at = now() WHERE id = $1 AND acknowledged_at IS NULL', [row.id]);
  res.json({ ok: true });
}));

// Razorpay webhook: payment.captured, payment.authorized, payment.failed, order.paid.
// No auth header: the HMAC of the raw body with the webhook secret is the auth.
router.post('/webhook', ah(async (req, res) => {
  const sig = req.headers['x-razorpay-signature'];
  if (!config.razorpay.webhookSecret || !razorpay.verifyWebhookSignature(req.rawBody || '', sig, config.razorpay.webhookSecret)) {
    throw new AppError(400, 'bad_signature', 'Invalid webhook signature');
  }
  const event = req.body || {};
  const p = event.payload && event.payload.payment && event.payload.payment.entity;
  const orderId = p && typeof p.order_id === 'string' ? p.order_id : null;

  // Razorpay retries until it gets a 2xx, and may deliver the same event twice.
  const eventId = req.headers['x-razorpay-event-id'];
  if (typeof eventId === 'string' && eventId) {
    const { rowCount } = await db.query(
      'INSERT INTO razorpay_events (event_id, event, order_id) VALUES ($1, $2, $3) ON CONFLICT DO NOTHING', [eventId, String(event.event || ''), orderId],
    );
    if (!rowCount) return res.json({ ok: true, duplicate: true });
  }
  // Unknown order (not ours): answer 200 so Razorpay stops retrying.
  if (!orderId || !(await payments.getPayment(orderId))) return res.json({ ok: true, ignored: event.event || null });

  try {
    switch (event.event) {
      case 'payment.captured':
      case 'order.paid': {
        const r = await payments.creditPayment(orderId, p);
        return res.json({ ok: true, credited: Boolean(r.ok && !r.duplicate), code: r.code });
      }
      case 'payment.authorized': {
        const row = await payments.captureAndCredit(orderId, p, (await payments.getPayment(orderId)).amount);
        return res.json({ ok: true, credited: Boolean(row && row.status === 'paid') });
      }
      case 'payment.failed':
        // Re-check with Razorpay: another attempt on the same order may still succeed.
        await payments.reconcile(orderId, { force: true });
        return res.json({ ok: true });
      default:
        return res.json({ ok: true, ignored: event.event || null });
    }
  } catch (e) {
    // Let Razorpay retry later: forget the event id so the retry is processed.
    if (typeof eventId === 'string' && eventId) await db.query('DELETE FROM razorpay_events WHERE event_id = $1', [eventId]);
    throw e;
  }
}));

module.exports = router;
