// Delivery streak: consecutive days with a successful delivery and no failed payment.
//
// How each day counts, walking back from the most recent day:
//   delivered                                  -> +1
//   skipped by the customer (skip / vacation)  -> neutral: the streak is frozen, not broken
//   not delivered, "missed delivery window"    -> neutral: that was our fault, not theirs
//   pending (today, route still running)       -> neutral
//   skipped for low wallet balance             -> breaks the streak (failed payment)
//   not delivered for any other reason         -> breaks the streak
// Days with no scheduled delivery have no row and are ignored.

const NEUTRAL_SKIP = new Set(['skip', 'vacation']);
const OUR_FAULT = new Set(['missed_delivery_window']);

function dayEffect(day) {
  if (day.status === 'delivered') return 'count';
  if (day.status === 'pending') return 'neutral';
  if (day.status === 'skipped') return NEUTRAL_SKIP.has(day.reason) ? 'neutral' : 'break';
  if (day.status === 'not_delivered') return OUR_FAULT.has(day.reason) ? 'neutral' : 'break';
  return 'neutral';
}

/** days: [{ date, status, reason }] in any order. Returns the current streak length. */
function currentStreak(days) {
  const sorted = [...days].sort((a, b) => (a.date < b.date ? 1 : -1));
  let streak = 0;
  for (const day of sorted) {
    const effect = dayEffect(day);
    if (effect === 'break') break;
    if (effect === 'count') streak += 1;
  }
  return streak;
}

// Milestones: streak length -> reward. Each is earned at most once per customer.
const MILESTONES = [
  { days: 7, reward: 2000, badge: 'Week Warrior', label: '₹20 wallet credit' },
  { days: 30, reward: 4000, badge: 'Monthly Regular', label: 'Free curd (₹40 wallet credit)' },
  { days: 90, reward: 15000, badge: 'Dairy Devotee', label: '₹150 wallet credit' },
];

/** Milestones reached by this streak that the customer has not been rewarded for yet. */
function newMilestones(streak, alreadyEarned) {
  const earned = new Set(alreadyEarned);
  return MILESTONES.filter((m) => streak >= m.days && !earned.has(m.days));
}

module.exports = { currentStreak, dayEffect, newMilestones, MILESTONES };
