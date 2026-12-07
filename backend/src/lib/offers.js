// Pure offer calculations. The server calls these with data it loaded itself;
// nothing here ever takes a price, discount or bonus from the app.
//
// Offer types:
//   intro_price    - "First 7 days of milk at ₹1": every unit of `category`
//                    is charged `value` paise, for up to `usage_limit` deliveries.
//   recharge_bonus - "₹100 bonus on a ₹2,000 recharge": a recharge of at least
//                    `min_amount` earns `value` paise (or `value`% if is_percent),
//                    at most `usage_limit` times per customer.

/** Is the offer switched on and inside its date window on `date` (IST 'YYYY-MM-DD')? */
function isOfferLive(offer, date) {
  if (!offer.is_active) return false;
  if (date < offer.starts_at) return false;
  if (offer.ends_at && date > offer.ends_at) return false;
  return true;
}

/**
 * Can this customer use the offer once more?
 * usedCount: how many times they already redeemed it.
 * isNewCustomer: no paid delivery / recharge before (decided by the caller).
 * A customer who already started a new-customer offer may finish it.
 */
function isEligible(offer, { usedCount, isNewCustomer }) {
  if (usedCount >= offer.usage_limit) return false;
  if (offer.eligibility === 'new_customers' && usedCount === 0 && !isNewCustomer) return false;
  return true;
}

/** Bonus (paise) one recharge_bonus offer gives on `amount` paise. */
function rechargeBonusFor(offer, amount) {
  if (offer.type !== 'recharge_bonus' || amount < offer.min_amount) return 0;
  return offer.is_percent ? Math.floor((amount * offer.value) / 100) : offer.value;
}

/**
 * Pick the single best recharge bonus (offers do not stack).
 * usage: { [offerId]: usedCount }
 * Returns { offer, bonus } or null.
 */
function bestRechargeBonus(offers, amount, { date, usage = {}, isNewCustomer = false }) {
  let best = null;
  for (const offer of offers) {
    if (offer.type !== 'recharge_bonus' || !isOfferLive(offer, date)) continue;
    if (!isEligible(offer, { usedCount: usage[offer.id] || 0, isNewCustomer })) continue;
    const bonus = rechargeBonusFor(offer, amount);
    if (bonus > 0 && (!best || bonus > best.bonus)) best = { offer, bonus };
  }
  return best;
}

/**
 * Price one delivery.
 * items: [{ product_id, quantity, unit_price, category }]
 * Returns { gross, discount, net, offer } where offer is the intro offer applied (or null).
 * Only the best single intro offer applies to a delivery.
 */
function priceDelivery(items, offers, { date, usage = {}, isNewCustomer = false }) {
  const gross = items.reduce((sum, it) => sum + it.unit_price * it.quantity, 0);
  let best = null;
  for (const offer of offers) {
    if (offer.type !== 'intro_price' || !isOfferLive(offer, date)) continue;
    if (!isEligible(offer, { usedCount: usage[offer.id] || 0, isNewCustomer })) continue;
    const discount = items
      .filter((it) => !offer.category || it.category === offer.category)
      .reduce((sum, it) => sum + Math.max(0, it.unit_price - offer.value) * it.quantity, 0);
    if (discount > 0 && (!best || discount > best.discount)) best = { offer, discount };
  }
  const discount = best ? best.discount : 0;
  return { gross, discount, net: gross - discount, offer: best ? best.offer : null };
}

module.exports = { isOfferLive, isEligible, rechargeBonusFor, bestRechargeBonus, priceDelivery };
