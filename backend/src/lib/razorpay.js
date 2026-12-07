// Razorpay helpers. The key secret only ever lives on the server.
const crypto = require('crypto');

const hmac = (secret, data) => crypto.createHmac('sha256', secret).update(data).digest('hex');

/** Constant-time compare of two hex strings. */
function safeEqual(a, b) {
  const ba = Buffer.from(String(a || ''), 'utf8');
  const bb = Buffer.from(String(b || ''), 'utf8');
  return ba.length === bb.length && crypto.timingSafeEqual(ba, bb);
}

/** Checkout success callback: signature = HMAC_SHA256(order_id + "|" + payment_id, key_secret). */
function verifyPaymentSignature({ orderId, paymentId, signature }, keySecret) {
  return safeEqual(hmac(keySecret, `${orderId}|${paymentId}`), signature);
}

/** Webhook: X-Razorpay-Signature = HMAC_SHA256(raw request body, webhook_secret). */
function verifyWebhookSignature(rawBody, signature, webhookSecret) {
  return safeEqual(hmac(webhookSecret, rawBody), signature);
}

/** Create an order through Razorpay's REST API. amount is in paise. */
async function createOrder({ amount, receipt, notes }, { keyId, keySecret }) {
  const res = await fetch('https://api.razorpay.com/v1/orders', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Basic ${Buffer.from(`${keyId}:${keySecret}`).toString('base64')}`,
    },
    body: JSON.stringify({ amount, currency: 'INR', receipt, notes }),
  });
  const body = await res.json();
  if (!res.ok) throw new Error(`Razorpay order failed: ${body.error ? body.error.description : res.status}`);
  return body;
}

module.exports = { verifyPaymentSignature, verifyWebhookSignature, createOrder, hmac };
