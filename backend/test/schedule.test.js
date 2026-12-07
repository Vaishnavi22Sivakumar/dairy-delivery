const { test } = require('node:test');
const assert = require('node:assert/strict');
const { subscriptionDeliversOn, buildCustomerOrder } = require('../src/lib/schedule');

const base = { id: 1, customer_id: 9, product_id: 1, quantity: 2, start_date: '2026-12-01', end_date: null, weekdays: [] };

test('daily delivers every day from start', () => {
  const sub = { ...base, frequency: 'daily' };
  assert.equal(subscriptionDeliversOn(sub, '2026-11-30'), false);
  assert.equal(subscriptionDeliversOn(sub, '2026-12-01'), true);
  assert.equal(subscriptionDeliversOn(sub, '2026-12-25'), true);
});

test('alternate days counts from the start date', () => {
  const sub = { ...base, frequency: 'alternate' };
  assert.equal(subscriptionDeliversOn(sub, '2026-12-01'), true);
  assert.equal(subscriptionDeliversOn(sub, '2026-12-02'), false);
  assert.equal(subscriptionDeliversOn(sub, '2026-12-03'), true);
});

test('chosen weekdays (Mon=1, Thu=4)', () => {
  const sub = { ...base, frequency: 'weekdays', weekdays: [1, 4] };
  assert.equal(subscriptionDeliversOn(sub, '2026-12-07'), true); // Monday
  assert.equal(subscriptionDeliversOn(sub, '2026-12-08'), false); // Tuesday
  assert.equal(subscriptionDeliversOn(sub, '2026-12-10'), true); // Thursday
});

test('end_date is inclusive', () => {
  const sub = { ...base, frequency: 'daily', end_date: '2026-12-05' };
  assert.equal(subscriptionDeliversOn(sub, '2026-12-05'), true);
  assert.equal(subscriptionDeliversOn(sub, '2026-12-06'), false);
});

test('a skip removes the subscription line and marks the day skipped', () => {
  const sub = { ...base, frequency: 'daily' };
  const pauses = [{ customer_id: 9, subscription_id: null, from_date: '2026-12-08', to_date: '2026-12-08', kind: 'skip' }];
  const order = buildCustomerOrder({ subscriptions: [sub], pauses, addons: [], date: '2026-12-08' });
  assert.deepEqual(order.items, []);
  assert.equal(order.skipped, true);
  assert.equal(order.skipKind, 'skip');
});

test('vacation pause covers a range; add-on still delivers on a paused day', () => {
  const sub = { ...base, frequency: 'daily' };
  const pauses = [{ customer_id: 9, subscription_id: null, from_date: '2026-12-10', to_date: '2026-12-15', kind: 'vacation' }];
  const addons = [{ product_id: 3, quantity: 1, delivery_date: '2026-12-12' }];
  const order = buildCustomerOrder({ subscriptions: [sub], pauses, addons, date: '2026-12-12' });
  assert.deepEqual(order.items, [{ product_id: 3, quantity: 1, source: 'addon' }]);
  assert.equal(order.skipped, false);
});

test('add-on is added on top of the subscription', () => {
  const sub = { ...base, frequency: 'daily' };
  const addons = [{ product_id: 3, quantity: 1, delivery_date: '2026-12-08' }];
  const order = buildCustomerOrder({ subscriptions: [sub], pauses: [], addons, date: '2026-12-08' });
  assert.equal(order.items.length, 2);
});
