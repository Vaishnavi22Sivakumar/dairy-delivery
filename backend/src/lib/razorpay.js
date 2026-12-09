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

class GatewayError extends Error {
  constructor(message, status, body) { super(message); this.status = status; this.body = body; }
}

/**
 * One authenticated call to Razorpay's REST API. Only the error description
 * is ever put in an error message: never the key secret or auth header.
 */
async function call(method, path, body, { keyId, keySecret }) {
  let res;
  try {
    res = await fetch(`https://api.razorpay.com/v1${path}`, {
      method,
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Basic ${Buffer.from(`${keyId}:${keySecret}`).toString('base64')}`,
      },
      body: body ? JSON.stringify(body) : undefined,
      signal: AbortSignal.timeout(10000),
    });
  } catch (e) {
    throw new GatewayError(`Razorpay not reachable: ${e.name}`, 0);
  }
  const json = await res.json().catch(() => ({}));
  if (!res.ok) throw new GatewayError(`Razorpay ${method} ${path.split('/')[1]} failed: ${json.error ? json.error.description : res.status}`, res.status, json);
  return json;
}

/** Create an order. amount is in paise. */
const createOrder = ({ amount, receipt, notes }, keys) => call('POST', '/orders', { amount, currency: 'INR', receipt, notes }, keys);
/** The order as Razorpay sees it: status created | attempted | paid. */
const fetchOrder = (orderId, keys) => call('GET', `/orders/${encodeURIComponent(orderId)}`, null, keys);
/** Every payment attempt made against the order. */
const fetchOrderPayments = async (orderId, keys) => (await call('GET', `/orders/${encodeURIComponent(orderId)}/payments`, null, keys)).items || [];
const fetchPayment = (paymentId, keys) => call('GET', `/payments/${encodeURIComponent(paymentId)}`, null, keys);
/** Capture an authorized payment (needed when the account does not auto-capture). */
const capturePayment = (paymentId, amount, keys) => call('POST', `/payments/${encodeURIComponent(paymentId)}/capture`, { amount, currency: 'INR' }, keys);

module.exports = {
  verifyPaymentSignature, verifyWebhookSignature, hmac, GatewayError,
  createOrder, fetchOrder, fetchOrderPayments, fetchPayment, capturePayment,
};
