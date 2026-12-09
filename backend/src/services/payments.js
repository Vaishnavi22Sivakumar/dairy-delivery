// Wallet recharge through Razorpay.
//
// The app never decides whether a payment worked. The flow is:
//   1. app asks us to create an order (POST /payments/recharge/order)
//   2. app opens Razorpay Checkout for that order
//   3. whatever Checkout says (success, error, back press, app killed), the app
//      asks the server for the order's status. The server asks Razorpay's API
//      which payments exist for the order and credits only a payment Razorpay
//      reports as captured, for exactly the order's amount.
//   4. the Razorpay webhook (payment.captured / order.paid / payment.failed),
//      checked with the webhook secret, does the same on its own, so the wallet
//      is credited even if the app never comes back.
// Every credit uses the wallet key 'razorpay:<order_id>', so whichever path
// arrives first wins and the others are no-ops: one order, one credit.
const db = require('../db');
const config = require('../config');
const time = require('../lib/time');
const razorpay = require('../lib/razorpay');
const { bestRechargeBonus } = require('../lib/offers');
const { applyWalletTx } = require('./wallet');
const { notify } = require('./notify');

// Checkout is opened with a 10 minute timeout. After this long with no payment
// attempt in progress at Razorpay, an unpaid order is closed as expired.
const PENDING_TTL_MS = 20 * 60 * 1000;
// A payment attempt still 'created' at Razorpay this long is given up on.
const ATTEMPT_TTL_MS = 24 * 60 * 60 * 1000;
// Don't ask Razorpay about the same order more than once in this window.
const RECHECK_MS = process.env.NODE_ENV === 'test' ? 0 : 2000;

/** Server-side bonus preview for a recharge amount (paise). */
async function rechargeBonusPreview(client, customerId, amount) {
  const [{ rows: offers }, { rows: usage }, { rows: [prior] }] = await Promise.all([
    client.query(`SELECT * FROM offers WHERE type = 'recharge_bonus'`),
    client.query('SELECT offer_id, COUNT(*)::int AS n FROM offer_redemptions WHERE customer_id = $1 GROUP BY 1', [customerId]),
    client.query(`SELECT COUNT(*)::int AS n FROM payments WHERE customer_id = $1 AND status = 'paid'`, [customerId]),
  ]);
  return bestRechargeBonus(offers, amount, {
    date: time.istDate(),
    usage: Object.fromEntries(usage.map((u) => [u.offer_id, u.n])),
    isNewCustomer: prior.n === 0,
  });
}

/**
 * Credit a payment that Razorpay reported as captured. `payment` is the
 * payment entity from Razorpay's API or a signature-checked webhook, never
 * from the app. Idempotent: safe to call from every path, any number of times.
 */
async function creditPayment(orderId, payment) {
  return db.withTransaction(async (client) => {
    const { rows: [pay] } = await client.query('SELECT * FROM payments WHERE razorpay_order_id = $1 FOR UPDATE', [orderId]);
    if (!pay) return { ok: false, code: 'unknown_order' };
    if (pay.status === 'paid') return { ok: true, duplicate: true, payment: pay };

    // The payment must be captured, for this order, for exactly what we asked.
    if (!payment || payment.status !== 'captured' || payment.order_id !== orderId
        || Number(payment.amount) !== Number(pay.amount) || (payment.currency || 'INR') !== 'INR') {
      const { rows: [row] } = await client.query(
        `UPDATE payments SET status = 'failed', failure_reason = $2, updated_at = now()
         WHERE id = $1 RETURNING *`, [pay.id, 'Payment did not match the order (amount, currency or order id)'],
      );
      console.warn(`[payments] order ${orderId}: payment ${payment && payment.id} rejected (mismatch)`);
      return { ok: false, code: 'mismatch', payment: row };
    }

    const credit = await applyWalletTx(client, {
      customerId: pay.customer_id, amount: pay.amount, type: 'recharge',
      description: `Wallet recharge (Razorpay ${payment.id})`, key: `razorpay:${orderId}`,
      meta: { order_id: orderId, payment_id: payment.id },
    });

    // Re-check the offer under the customer lock (applyWalletTx took it), so
    // two parallel recharges can't both use a one-time bonus.
    let bonus = 0;
    if (pay.offer_id && credit.applied) {
      const best = await rechargeBonusPreview(client, pay.customer_id, pay.amount);
      if (best && best.offer.id === pay.offer_id) {
        bonus = best.bonus;
        await client.query(
          `INSERT INTO offer_redemptions (offer_id, customer_id, ref, discount) VALUES ($1, $2, $3, $4) ON CONFLICT DO NOTHING`,
          [pay.offer_id, pay.customer_id, `razorpay:${orderId}`, bonus],
        );
        await applyWalletTx(client, {
          customerId: pay.customer_id, amount: bonus, type: 'offer_bonus',
          description: `Offer: ${best.offer.name}`, key: `offer:razorpay:${orderId}`,
          meta: { offer_id: pay.offer_id, order_id: orderId },
        });
      }
    }

    // A payment that succeeds after the app already showed "failed" (late
    // webhook, slow UPI) clears acknowledged_at, so the next launch shows
    // the success instead of the user never finding out.
    const lateAfterResult = pay.status !== 'created';
    const { rows: [updated] } = await client.query(
      `UPDATE payments SET status = 'paid', razorpay_payment_id = $2, paid_at = now(), bonus = $3,
              method = $4, failure_reason = NULL, updated_at = now(),
              acknowledged_at = CASE WHEN $5 THEN NULL ELSE acknowledged_at END
       WHERE id = $1 RETURNING *`, [pay.id, payment.id, bonus, payment.method || null, lateAfterResult],
    );
    if (credit.applied) {
      await notify(client, pay.customer_id, 'Wallet recharged',
        `₹${(pay.amount / 100).toFixed(2)} added${bonus ? ` + ₹${(bonus / 100).toFixed(2)} bonus` : ''}.`);
    }
    return { ok: true, duplicate: !credit.applied, payment: updated };
  });
}

/** Close an unpaid order. Never touches a paid one. */
async function closeUnpaid(orderId, status, reason) {
  const { rows: [row] } = await db.query(
    `UPDATE payments SET status = $2, failure_reason = $3, updated_at = now()
     WHERE razorpay_order_id = $1 AND status <> 'paid' RETURNING *`, [orderId, status, reason],
  );
  return row;
}

const getPayment = async (orderId) => (await db.query('SELECT * FROM payments WHERE razorpay_order_id = $1', [orderId])).rows[0];

/** Capture an authorized payment, then credit it. Tolerates a parallel capture. */
async function captureAndCredit(orderId, payment, amount) {
  let captured;
  try {
    captured = await razorpay.capturePayment(payment.id, amount, config.razorpay);
  } catch (e) {
    // Someone (webhook, auto-capture, another poll) captured it first: re-read.
    captured = await razorpay.fetchPayment(payment.id, config.razorpay);
  }
  if (captured.status !== 'captured') return null;
  return (await creditPayment(orderId, captured)).payment;
}

/**
 * Work out the real status of an order by asking Razorpay, and settle it.
 * checkoutClosed: the app's Checkout is no longer open (any call from the
 * status screen), so an order with no payment attempt at all is cancelled.
 * Returns the payments row (after any change), plus gatewayError when
 * Razorpay could not be reached (status is then left as it was).
 */
async function reconcile(orderId, { checkoutClosed = false, force = false } = {}) {
  const pay = await getPayment(orderId);
  if (!pay || pay.status === 'paid') return { row: pay };
  if (!force && pay.last_checked_at && Date.now() - new Date(pay.last_checked_at).getTime() < RECHECK_MS) return { row: pay };

  let attempts;
  try {
    attempts = await razorpay.fetchOrderPayments(orderId, config.razorpay);
  } catch (e) {
    console.warn(`[payments] order ${orderId}: ${e.message}`);
    return { row: pay, gatewayError: true };
  }
  await db.query('UPDATE payments SET last_checked_at = now() WHERE id = $1', [pay.id]);

  const captured = attempts.find((p) => p.status === 'captured');
  if (captured) {
    const r = await creditPayment(orderId, captured);
    return { row: r.payment };
  }
  const authorized = attempts.find((p) => p.status === 'authorized');
  if (authorized) {
    const row = await captureAndCredit(orderId, authorized, pay.amount).catch((e) => {
      console.warn(`[payments] order ${orderId}: capture failed: ${e.message}`);
      return null;
    });
    return { row: row || await getPayment(orderId) };
  }
  if (pay.status !== 'created') return { row: pay }; // already closed; a late capture above would have reopened it

  const age = Date.now() - new Date(pay.created_at).getTime();
  const inProgress = attempts.filter((p) => p.status === 'created');
  if (inProgress.length) {
    // e.g. UPI request sent, user hasn't approved yet: genuinely pending.
    if (age > ATTEMPT_TTL_MS) return { row: await closeUnpaid(orderId, 'expired', 'The bank did not confirm the payment in time. No money was taken.') };
    return { row: pay };
  }
  if (attempts.length) {
    const last = attempts.slice().sort((a, b) => (b.created_at || 0) - (a.created_at || 0))[0];
    return { row: await closeUnpaid(orderId, 'failed', last.error_description || 'The payment failed. No money was taken.') };
  }
  if (checkoutClosed) return { row: await closeUnpaid(orderId, 'cancelled', 'Payment was cancelled. No money was taken.') };
  if (age > PENDING_TTL_MS) return { row: await closeUnpaid(orderId, 'expired', 'The payment was not completed. No money was taken.') };
  return { row: pay };
}

/** What the app sees: pending | success | failed, plus details. */
function publicStatus(row, extra = {}) {
  const state = row.status === 'paid' ? 'success' : row.status === 'created' ? 'pending' : 'failed';
  return {
    orderId: row.razorpay_order_id,
    status: state,
    detail: row.status, // created | paid | failed | cancelled | expired
    amount: row.amount,
    bonus: row.status === 'paid' ? row.bonus : 0,
    paymentId: row.razorpay_payment_id,
    method: row.method,
    reason: row.failure_reason,
    createdAt: row.created_at,
    paidAt: row.paid_at,
    acknowledged: Boolean(row.acknowledged_at),
    ...extra,
  };
}

module.exports = {
  rechargeBonusPreview, creditPayment, reconcile, closeUnpaid, captureAndCredit, publicStatus, getPayment,
  PENDING_TTL_MS,
};
