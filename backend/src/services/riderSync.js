// Rider actions: Delivered / Not delivered, online or replayed from an offline queue.
//
// Offline rules:
//  * The phone gives every action a unique client_action_id (a UUID) when the
//    rider taps. Replaying it any number of times returns the first result and
//    never applies it again (rider_actions primary key + wallet idempotency key).
//  * We don't trust the phone's wall clock. The phone sends `age_ms`: how long ago
//    the tap happened, measured with its monotonic clock (time since boot), which
//    changing the clock in settings doesn't affect. The server estimates
//    event time = time the server received it - age_ms.
//  * A Delivered action counts only if that estimate is before the lockout.
const db = require('../db');
const time = require('../lib/time');
const { getSettings } = require('./settings');
const { applyWalletTx } = require('./wallet');
const { awardMilestones } = require('./rewards');
const { notify } = require('./notify');

const NOT_DELIVERED_REASONS = ['customer_unavailable', 'gate_locked', 'address_not_found'];
const MAX_AGE_MS = 24 * 60 * 60 * 1000;       // older queued actions are refused
const CLOCK_SKEW_WARN_MS = 10 * 60 * 1000;    // flag phones whose clock is >10 min off
const MAX_CASH_PAISE = 1000000;               // ₹10,000 at one stop is surely a typo

function validate(a) {
  if (!a || typeof a !== 'object' || Array.isArray(a)) return 'each action must be an object';
  if (typeof a.client_action_id !== 'string' || a.client_action_id.length < 8 || a.client_action_id.length > 100) {
    return 'client_action_id is required (8 to 100 characters)';
  }
  if (!Number.isInteger(a.delivery_id)) return 'delivery_id is required';
  if (!['delivered', 'not_delivered'].includes(a.type)) return 'type must be delivered or not_delivered';
  if (a.type === 'not_delivered' && !NOT_DELIVERED_REASONS.includes(a.reason)) {
    return `reason must be one of ${NOT_DELIVERED_REASONS.join(', ')}`;
  }
  if (a.type === 'delivered' && !a.photo_url && !(Number.isFinite(a.lat) && Number.isFinite(a.lng))) {
    return 'proof of delivery needs a photo or GPS location';
  }
  if ((a.lat != null || a.lng != null) && !(Number.isFinite(a.lat) && Number.isFinite(a.lng) && Math.abs(a.lat) <= 90 && Math.abs(a.lng) <= 180)) {
    return 'lat and lng must be valid coordinates';
  }
  if (a.photo_url != null && (typeof a.photo_url !== 'string' || !/^https:\/\//.test(a.photo_url) || a.photo_url.length > 2000)) {
    return 'photo_url must be an https link';
  }
  if (a.bottles_collected != null && (!Number.isInteger(a.bottles_collected) || a.bottles_collected < 0 || a.bottles_collected > 50)) {
    return 'bottles_collected must be a whole number from 0 to 50';
  }
  if (a.cash_collected != null) {
    if (!Number.isInteger(a.cash_collected) || a.cash_collected < 0 || a.cash_collected > MAX_CASH_PAISE) {
      return 'cash_collected must be whole paise from 0 to 1000000 (₹10,000)';
    }
    if (a.type !== 'delivered' && a.cash_collected > 0) return 'cash can only be collected with a Delivered action';
  }
  if (a.age_ms != null && (!Number.isInteger(a.age_ms) || a.age_ms < 0 || a.age_ms > MAX_AGE_MS)) {
    return 'age_ms must be between 0 and 24 hours';
  }
  return null;
}

/** Server's estimate of when the rider actually tapped. Pure, for tests. */
function estimateEventTime(receivedAt, ageMs) {
  return new Date(receivedAt.getTime() - (ageMs || 0));
}

/**
 * Decide what a valid action does to a delivery in its current state. Pure, for tests.
 * Returns { ok: true, newStatus } or { ok: false, code, message }.
 */
function decide(delivery, action, eventAt, settings) {
  const lockout = time.lockoutInstant(delivery.delivery_date, settings.riderLockout);
  const lockedAt = time.cutoffInstant(delivery.delivery_date, settings.orderCutoff);

  if (delivery.status === 'skipped') return { ok: false, code: 'skipped', message: 'Customer skipped this day' };
  if (eventAt < lockedAt) return { ok: false, code: 'implausible_time', message: 'Action time is before this route existed' };
  if (eventAt >= lockout) {
    return { ok: false, code: 'locked_out', message: `Deliveries for ${delivery.delivery_date} closed at ${settings.riderLockout} IST` };
  }

  if (action.type === 'delivered') {
    if (delivery.status === 'delivered') return { ok: true, newStatus: 'delivered', noop: true };
    // pending, a rider's own earlier Not delivered (corrected before lockout),
    // or auto-closed at lockout while this tap was still queued offline.
    return { ok: true, newStatus: 'delivered' };
  }
  // not_delivered
  if (delivery.status === 'delivered') {
    return { ok: false, code: 'already_delivered', message: 'Stop is already delivered; ask admin to refund if needed' };
  }
  if (delivery.status === 'not_delivered') return { ok: true, newStatus: 'not_delivered', noop: true };
  return { ok: true, newStatus: 'not_delivered' };
}

/** Process one action in its own transaction. Returns the stored result. */
async function processAction(riderId, action, receivedAt = new Date()) {
  const invalid = validate(action);
  if (invalid) return { client_action_id: action && action.client_action_id, ok: false, code: 'invalid', message: invalid };

  const settings = await getSettings();
  return db.withTransaction(async (client) => {
    // 1. Claim the action id. If it exists, this is a replay: return what we said before.
    //    (A concurrent replay waits here on the primary key until the first commits.)
    const claim = await client.query(
      `INSERT INTO rider_actions (client_action_id, rider_id, delivery_id, payload, result)
       VALUES ($1, $2, $3, $4, '{}') ON CONFLICT (client_action_id) DO NOTHING RETURNING client_action_id`,
      [action.client_action_id, riderId, action.delivery_id, action],
    );
    if (!claim.rows.length) {
      const { rows: [prev] } = await client.query('SELECT result FROM rider_actions WHERE client_action_id = $1', [action.client_action_id]);
      return { ...prev.result, replay: true };
    }

    const result = await applyAction(client, riderId, action, receivedAt, settings);
    await client.query('UPDATE rider_actions SET result = $2 WHERE client_action_id = $1', [action.client_action_id, result]);
    return result;
  });
}

async function applyAction(client, riderId, action, receivedAt, settings) {
  const base = { client_action_id: action.client_action_id, delivery_id: action.delivery_id };
  const { rows: [delivery] } = await client.query('SELECT * FROM deliveries WHERE id = $1 FOR UPDATE', [action.delivery_id]);
  if (!delivery || delivery.rider_id !== riderId) return { ...base, ok: false, code: 'not_found', message: 'Stop not on your route' };

  const eventAt = estimateEventTime(receivedAt, action.age_ms);
  const decision = decide(delivery, action, eventAt, settings);
  if (!decision.ok) return { ...base, ok: false, code: decision.code, message: decision.message, status: delivery.status };

  let clockWarning;
  if (action.device_time) {
    const skew = Math.abs(new Date(action.device_time).getTime() - eventAt.getTime());
    if (skew > CLOCK_SKEW_WARN_MS) clockWarning = `Phone clock differs from server estimate by ${Math.round(skew / 60000)} min`;
  }
  if (decision.noop) {
    // A second Delivered tap can still carry the cash the rider forgot to enter the first time.
    const cash = action.type === 'delivered' ? await recordCash(client, riderId, delivery, action.cash_collected) : 0;
    return { ...base, ok: true, status: delivery.status, already: true, cash_collected: cash || undefined };
  }

  if (decision.newStatus === 'delivered') {
    await client.query(
      `UPDATE deliveries SET status = 'delivered', reason = NULL, proof_photo_url = $2, proof_lat = $3, proof_lng = $4,
         event_at = $5, synced_at = $6, bottles_collected = $7 WHERE id = $1`,
      [delivery.id, action.photo_url || null, action.lat ?? null, action.lng ?? null, eventAt, receivedAt,
        Number.isInteger(action.bottles_collected) ? action.bottles_collected : 0],
    );
    // Charge exactly once per delivery, however many times this runs.
    if (delivery.amount > 0) {
      await applyWalletTx(client, {
        customerId: delivery.customer_id, amount: -delivery.amount, type: 'delivery',
        description: `Delivery on ${delivery.delivery_date}`, key: `delivery:${delivery.id}`,
        meta: { delivery_id: delivery.id, discount: delivery.discount, offer_id: delivery.offer_id },
      });
    }
    if (delivery.offer_id) {
      await client.query(
        `INSERT INTO offer_redemptions (offer_id, customer_id, ref, discount) VALUES ($1, $2, $3, $4)
         ON CONFLICT DO NOTHING`, [delivery.offer_id, delivery.customer_id, `delivery:${delivery.id}`, delivery.discount],
      );
    }
    const cash = await recordCash(client, riderId, delivery, action.cash_collected);
    await notify(client, delivery.customer_id, 'Delivered ✅', cash
      ? `Your milk has been delivered. We received ₹${(cash / 100).toFixed(2)} in cash, thank you!`
      : 'Your milk has been delivered. Have a fresh morning!');
    const { streak, awarded } = await awardMilestones(client, delivery.customer_id);
    return { ...base, ok: true, status: 'delivered', event_at: eventAt.toISOString(), streak, awarded, clockWarning, cash_collected: cash };
  }

  await client.query(
    `UPDATE deliveries SET status = 'not_delivered', reason = $2, proof_lat = $3, proof_lng = $4, proof_photo_url = $5,
       event_at = $6, synced_at = $7 WHERE id = $1`,
    [delivery.id, action.reason, action.lat ?? null, action.lng ?? null, action.photo_url || null, eventAt, receivedAt],
  );
  await notify(client, delivery.customer_id, 'Delivery not completed',
    `Our rider couldn't deliver today (${action.reason.replace(/_/g, ' ')}). You have not been charged.`);
  return { ...base, ok: true, status: 'not_delivered', event_at: eventAt.toISOString(), clockWarning };
}

/**
 * Cash on delivery: store the amount on the stop and credit the customer's wallet.
 * At most once per stop (wallet key 'cash:<delivery id>'), so an offline queue that
 * replays, or a second tap, never counts the same cash twice. Returns paise recorded now.
 */
async function recordCash(client, riderId, delivery, amount) {
  if (!Number.isInteger(amount) || amount <= 0 || delivery.cash_collected > 0) return 0;
  const r = await applyWalletTx(client, {
    customerId: delivery.customer_id, amount, type: 'cash',
    description: `Cash paid to rider on ${delivery.delivery_date}`, key: `cash:${delivery.id}`,
    meta: { delivery_id: delivery.id, rider_id: riderId },
  });
  if (!r.applied) return 0;
  await client.query('UPDATE deliveries SET cash_collected = $2 WHERE id = $1', [delivery.id, amount]);
  return amount;
}

module.exports = { processAction, decide, estimateEventTime, validate, NOT_DELIVERED_REASONS };
