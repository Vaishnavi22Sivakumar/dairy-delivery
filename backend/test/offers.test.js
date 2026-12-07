const { test } = require('node:test');
const assert = require('node:assert/strict');
const o = require('../src/lib/offers');

const intro = {
  id: 1, type: 'intro_price', value: 100, category: 'milk', eligibility: 'new_customers',
  usage_limit: 7, starts_at: '2026-12-01', ends_at: null, is_active: true,
};
const bonus = {
  id: 2, type: 'recharge_bonus', value: 10000, is_percent: false, min_amount: 200000,
  eligibility: 'all', usage_limit: 1, starts_at: '2026-12-01', ends_at: '2026-12-31', is_active: true,
};
const milk = { product_id: 1, quantity: 2, unit_price: 3000, category: 'milk' };
const curd = { product_id: 2, quantity: 1, unit_price: 4000, category: 'curd' };
const ctx = { date: '2026-12-08', usage: {}, isNewCustomer: true };

test('intro price: milk at ₹1 per unit, curd at full price', () => {
  const r = o.priceDelivery([milk, curd], [intro], ctx);
  assert.equal(r.gross, 10000);
  assert.equal(r.discount, 2 * (3000 - 100));
  assert.equal(r.net, 200 + 4000);
  assert.equal(r.offer.id, 1);
});

test('intro price stops after the usage limit (7 deliveries)', () => {
  const r = o.priceDelivery([milk], [intro], { ...ctx, usage: { 1: 7 } });
  assert.equal(r.discount, 0);
  assert.equal(r.offer, null);
});

test('intro price: existing customer is not eligible, but a new one who started can finish', () => {
  assert.equal(o.priceDelivery([milk], [intro], { ...ctx, isNewCustomer: false }).discount, 0);
  assert.ok(o.priceDelivery([milk], [intro], { ...ctx, isNewCustomer: false, usage: { 1: 3 } }).discount > 0);
});

test('offer outside its dates or switched off does not apply', () => {
  assert.equal(o.priceDelivery([milk], [{ ...intro, starts_at: '2026-12-09' }], ctx).discount, 0);
  assert.equal(o.priceDelivery([milk], [{ ...intro, is_active: false }], ctx).discount, 0);
  assert.equal(o.isOfferLive(bonus, '2027-01-01'), false);
  assert.equal(o.isOfferLive(bonus, '2026-12-31'), true); // end date inclusive
});

test('recharge bonus: ₹100 on ₹2,000, nothing below the minimum', () => {
  assert.equal(o.bestRechargeBonus([bonus], 200000, ctx).bonus, 10000);
  assert.equal(o.bestRechargeBonus([bonus], 199900, ctx), null);
});

test('recharge bonus respects the per-customer usage limit', () => {
  assert.equal(o.bestRechargeBonus([bonus], 500000, { ...ctx, usage: { 2: 1 } }), null);
});

test('percent bonus and best-of selection (no stacking)', () => {
  const pct = { ...bonus, id: 3, value: 10, is_percent: true, min_amount: 100000 };
  const best = o.bestRechargeBonus([bonus, pct], 300000, ctx);
  assert.equal(best.offer.id, 3);
  assert.equal(best.bonus, 30000);
});
