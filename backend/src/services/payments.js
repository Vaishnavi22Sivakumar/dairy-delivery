// Wallet recharge through Razorpay test mode.
// Flow: app asks us to create an order -> app opens Razorpay Checkout ->
// app sends us (order_id, payment_id, signature) -> we verify the signature
// with our secret -> only then we credit. A webhook (payment.captured) does
// the same credit as a backup. Both paths use the key 'razorpay:<order_id>',
// so however many times they arrive, the wallet is credited once.
const db = require('../db');
const time = require('../lib/time');
const { bestRechargeBonus } = require('../lib/offers');
const { applyWalletTx } = require('./wallet');
const { notify } = require('./notify');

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
 * Credit a verified payment. Idempotent: safe to call from both the
 * checkout callback and the webhook, any number of times.
 */
async function creditPayment(orderId, paymentId) {
  return db.withTransaction(async (client) => {
    const { rows: [pay] } = await client.query('SELECT * FROM payments WHERE razorpay_order_id = $1 FOR UPDATE', [orderId]);
    if (!pay) return { ok: false, code: 'unknown_order' };
    if (pay.status === 'paid') return { ok: true, duplicate: true, payment: pay };

    const credit = await applyWalletTx(client, {
      customerId: pay.customer_id, amount: pay.amount, type: 'recharge',
      description: `Wallet recharge (Razorpay ${paymentId})`, key: `razorpay:${orderId}`,
      meta: { order_id: orderId, payment_id: paymentId },
    });

    // Re-check the offer under the customer lock (applyWalletTx took it), so
    // two parallel recharges can't both use a one-time bonus.
    let bonus = 0;
    if (pay.offer_id) {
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

    const { rows: [updated] } = await client.query(
      `UPDATE payments SET status = 'paid', razorpay_payment_id = $2, paid_at = now(), bonus = $3
       WHERE id = $1 RETURNING *`, [pay.id, paymentId, bonus],
    );
    await notify(client, pay.customer_id, 'Wallet recharged',
      `₹${(pay.amount / 100).toFixed(2)} added${bonus ? ` + ₹${(bonus / 100).toFixed(2)} bonus` : ''}.`);
    return { ok: true, duplicate: !credit.applied, payment: updated };
  });
}

module.exports = { rechargeBonusPreview, creditPayment };
