const { test } = require('node:test');
const assert = require('node:assert/strict');
const { currentStreak, newMilestones } = require('../src/lib/streak');

const d = (date, status, reason = null) => ({ date, status, reason });

test('counts consecutive delivered days', () => {
  assert.equal(currentStreak([d('2026-12-05', 'delivered'), d('2026-12-06', 'delivered'), d('2026-12-07', 'delivered')]), 3);
});

test('a customer failure breaks the streak', () => {
  assert.equal(currentStreak([
    d('2026-12-04', 'delivered'), d('2026-12-05', 'not_delivered', 'customer_unavailable'),
    d('2026-12-06', 'delivered'), d('2026-12-07', 'delivered'),
  ]), 2);
});

test('vacation and skips freeze the streak instead of breaking it', () => {
  assert.equal(currentStreak([
    d('2026-12-01', 'delivered'), d('2026-12-02', 'skipped', 'vacation'), d('2026-12-03', 'skipped', 'vacation'),
    d('2026-12-04', 'delivered'), d('2026-12-05', 'skipped', 'skip'), d('2026-12-06', 'delivered'),
  ]), 3);
});

test('our missed delivery window does not punish the customer', () => {
  assert.equal(currentStreak([d('2026-12-05', 'delivered'), d('2026-12-06', 'not_delivered', 'missed_delivery_window'), d('2026-12-07', 'delivered')]), 2);
});

test('low balance (failed payment) breaks the streak', () => {
  assert.equal(currentStreak([d('2026-12-05', 'delivered'), d('2026-12-06', 'skipped', 'low_balance'), d('2026-12-07', 'delivered')]), 1);
});

test('today pending does not break it', () => {
  assert.equal(currentStreak([d('2026-12-06', 'delivered'), d('2026-12-07', 'pending')]), 1);
});

test('milestones are only returned once', () => {
  assert.deepEqual(newMilestones(7, []).map((m) => m.days), [7]);
  assert.deepEqual(newMilestones(7, [7]), []);
  assert.deepEqual(newMilestones(31, [7]).map((m) => m.days), [30]);
});
