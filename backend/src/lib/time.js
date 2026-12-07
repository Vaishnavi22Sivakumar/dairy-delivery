// IST time helpers. India has no daylight saving, so IST is always UTC+05:30.
// Every business rule (cutoff, lockout, "today", "tomorrow") goes through here
// and uses the SERVER's clock, never the phone's.

const IST_OFFSET_MS = (5 * 60 + 30) * 60 * 1000;
const DAY_MS = 24 * 60 * 60 * 1000;

const pad = (n) => String(n).padStart(2, '0');

/** IST calendar date 'YYYY-MM-DD' for an instant (Date). */
function istDate(instant = new Date()) {
  const d = new Date(instant.getTime() + IST_OFFSET_MS);
  return `${d.getUTCFullYear()}-${pad(d.getUTCMonth() + 1)}-${pad(d.getUTCDate())}`;
}

/** 'HH:MM' wall-clock time in IST for an instant. */
function istTime(instant = new Date()) {
  const d = new Date(instant.getTime() + IST_OFFSET_MS);
  return `${pad(d.getUTCHours())}:${pad(d.getUTCMinutes())}`;
}

/** The instant (Date) for an IST date + 'HH:MM'. */
function istInstant(dateStr, hhmm = '00:00') {
  const [y, m, d] = dateStr.split('-').map(Number);
  const [hh, mm] = hhmm.split(':').map(Number);
  return new Date(Date.UTC(y, m - 1, d, hh, mm) - IST_OFFSET_MS);
}

/** Add n calendar days to 'YYYY-MM-DD'. */
function addDays(dateStr, n) {
  const [y, m, d] = dateStr.split('-').map(Number);
  const t = new Date(Date.UTC(y, m - 1, d) + n * DAY_MS);
  return `${t.getUTCFullYear()}-${pad(t.getUTCMonth() + 1)}-${pad(t.getUTCDate())}`;
}

/** Whole days from a to b (b - a). */
function daysBetween(a, b) {
  return Math.round((istInstant(b) - istInstant(a)) / DAY_MS);
}

/** 0 = Sunday ... 6 = Saturday for an IST date. */
function weekday(dateStr) {
  const [y, m, d] = dateStr.split('-').map(Number);
  return new Date(Date.UTC(y, m - 1, d)).getUTCDay();
}

function isValidDate(s) {
  return typeof s === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(s) && addDays(s, 0) === s;
}

function isValidHHMM(s) {
  return typeof s === 'string' && /^([01]\d|2[0-3]):[0-5]\d$/.test(s);
}

// ---------- Order cutoff ----------

/** Orders for deliveryDate lock at `cutoff` (e.g. 20:00) IST on the previous day. */
function cutoffInstant(deliveryDate, cutoff) {
  return istInstant(addDays(deliveryDate, -1), cutoff);
}

function isOrderLocked(deliveryDate, now, cutoff) {
  return now.getTime() >= cutoffInstant(deliveryDate, cutoff).getTime();
}

/**
 * The first delivery date a customer can still change.
 * Before tonight's cutoff: tomorrow. At or after it: the day after tomorrow.
 */
function earliestEditableDate(now, cutoff) {
  const today = istDate(now);
  return isOrderLocked(addDays(today, 1), now, cutoff) ? addDays(today, 2) : addDays(today, 1);
}

// ---------- Rider lockout ----------

/** Riders cannot mark a stop Delivered at or after `lockout` (e.g. 07:00) IST on the delivery date. */
function lockoutInstant(deliveryDate, lockout) {
  return istInstant(deliveryDate, lockout);
}

function isAfterLockout(deliveryDate, instant, lockout) {
  return instant.getTime() >= lockoutInstant(deliveryDate, lockout).getTime();
}

module.exports = {
  IST_OFFSET_MS,
  istDate,
  istTime,
  istInstant,
  addDays,
  daysBetween,
  weekday,
  isValidDate,
  isValidHHMM,
  cutoffInstant,
  isOrderLocked,
  earliestEditableDate,
  lockoutInstant,
  isAfterLockout,
};
