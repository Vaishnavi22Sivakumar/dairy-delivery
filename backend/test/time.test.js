const { test } = require('node:test');
const assert = require('node:assert/strict');
const t = require('../src/lib/time');

// Helper: build an instant from an IST wall-clock time.
const ist = (date, hhmm) => t.istInstant(date, hhmm);

test('istDate uses IST, not UTC: 19:00 UTC is already the next day in IST', () => {
  assert.equal(t.istDate(new Date('2026-12-07T19:00:00Z')), '2026-12-08'); // 00:30 IST
  assert.equal(t.istDate(new Date('2026-12-07T18:29:00Z')), '2026-12-07'); // 23:59 IST
});

test('istInstant converts IST wall time to UTC', () => {
  assert.equal(ist('2026-12-08', '07:00').toISOString(), '2026-12-08T01:30:00.000Z');
});

test('addDays handles month and year rollover', () => {
  assert.equal(t.addDays('2026-12-31', 1), '2027-01-01');
  assert.equal(t.addDays('2026-03-01', -1), '2026-02-28');
});

// ---------- Order cutoff ----------
test('cutoff: order for 8 Dec locks at 20:00 IST on 7 Dec', () => {
  assert.equal(t.cutoffInstant('2026-12-08', '20:00').toISOString(), '2026-12-07T14:30:00.000Z');
  assert.equal(t.isOrderLocked('2026-12-08', ist('2026-12-07', '19:59'), '20:00'), false);
  assert.equal(t.isOrderLocked('2026-12-08', ist('2026-12-07', '20:00'), '20:00'), true);
});

test('cutoff: change at 19:59 applies tomorrow, at 20:05 applies the day after', () => {
  assert.equal(t.earliestEditableDate(ist('2026-12-07', '19:59'), '20:00'), '2026-12-08');
  assert.equal(t.earliestEditableDate(ist('2026-12-07', '20:05'), '20:00'), '2026-12-09');
});

test('cutoff: just after midnight, tomorrow is editable again', () => {
  assert.equal(t.earliestEditableDate(ist('2026-12-08', '00:30'), '20:00'), '2026-12-09');
});

test('cutoff: configurable cutoff time is respected', () => {
  assert.equal(t.earliestEditableDate(ist('2026-12-07', '21:30'), '22:00'), '2026-12-08');
  assert.equal(t.earliestEditableDate(ist('2026-12-07', '21:30'), '21:00'), '2026-12-09');
});

test('cutoff: the device time zone is irrelevant, only the instant matters', () => {
  // 14:35 UTC = 20:05 IST, whatever zone a phone shows it in.
  assert.equal(t.earliestEditableDate(new Date('2026-12-07T14:35:00Z'), '20:00'), '2026-12-09');
});

// ---------- Rider lockout ----------
test('lockout: 06:59 IST is allowed, 07:00 IST is locked', () => {
  assert.equal(t.isAfterLockout('2026-12-08', ist('2026-12-08', '06:59'), '07:00'), false);
  assert.equal(t.isAfterLockout('2026-12-08', ist('2026-12-08', '07:00'), '07:00'), true);
});

test('lockout: configurable lockout time', () => {
  assert.equal(t.isAfterLockout('2026-12-08', ist('2026-12-08', '07:15'), '07:30'), false);
});

test('validators', () => {
  assert.ok(t.isValidDate('2026-02-28'));
  assert.ok(!t.isValidDate('2026-02-30'));
  assert.ok(t.isValidHHMM('07:00'));
  assert.ok(!t.isValidHHMM('7:00'));
  assert.ok(!t.isValidHHMM('24:00'));
});
