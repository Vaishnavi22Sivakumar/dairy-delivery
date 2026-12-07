// Pure functions that decide what a customer gets on a given date.
// Used for the live demand sheet, for locking a day into deliveries, and by the
// consumer's "tomorrow" view, so all three always agree.
const { addDays, daysBetween, weekday } = require('./time');

/** Does this subscription row deliver on `date` (ignoring pauses)? */
function subscriptionDeliversOn(sub, date) {
  if (date < sub.start_date) return false;
  if (sub.end_date && date > sub.end_date) return false;
  switch (sub.frequency) {
    case 'daily':
      return true;
    case 'alternate':
      // Every other day counted from the start date.
      return daysBetween(sub.start_date, date) % 2 === 0;
    case 'weekdays':
      return (sub.weekdays || []).includes(weekday(date));
    default:
      return false;
  }
}

/** Is this subscription paused or skipped on `date`? Returns the pause row or null. */
function findPause(sub, pauses, date) {
  return pauses.find((p) =>
    p.customer_id === sub.customer_id
    && (p.subscription_id == null || p.subscription_id === sub.id)
    && date >= p.from_date && date <= p.to_date) || null;
}

/**
 * Build one customer's order for `date`.
 * Returns { items: [{product_id, quantity, source}], skipped: bool, skipKind }
 * `skipped` is true when they would have had a delivery but every
 * subscription line is paused and there is no add-on.
 */
function buildCustomerOrder({ subscriptions, pauses, addons, date }) {
  const items = [];
  let scheduled = 0;
  let skipKind = null;

  for (const sub of subscriptions) {
    if (!subscriptionDeliversOn(sub, date)) continue;
    scheduled += 1;
    const pause = findPause(sub, pauses, date);
    if (pause) { skipKind = pause.kind; continue; }
    items.push({ product_id: sub.product_id, quantity: sub.quantity, source: 'subscription' });
  }
  for (const a of addons) {
    if (a.delivery_date === date) items.push({ product_id: a.product_id, quantity: a.quantity, source: 'addon' });
  }
  return { items, skipped: scheduled > 0 && items.length === 0, skipKind };
}

/** Average daily cost of a customer's active subscriptions (paise), for the low-balance warning. */
function averageDailyCost(subscriptions, pricesById, fromDate, days = 14) {
  if (!subscriptions.length) return 0;
  let total = 0;
  for (let i = 0; i < days; i += 1) {
    const date = addDays(fromDate, i);
    for (const sub of subscriptions) {
      if (subscriptionDeliversOn(sub, date)) total += (pricesById[sub.product_id] || 0) * sub.quantity;
    }
  }
  return Math.round(total / days);
}

module.exports = { subscriptionDeliversOn, findPause, buildCustomerOrder, averageDailyCost };
