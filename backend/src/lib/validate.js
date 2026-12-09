// Input checks shared by the routes. Each one throws a 400 with a message the
// apps can show as is, so a bad value never reaches SQL as a 500.
const time = require('./time');
const { badRequest } = require('./errors');

/** A positive whole-number id, e.g. from a URL like /products/:id. */
function id(v, name = 'id') {
  const n = Number(v);
  if (v === '' || v == null || !Number.isSafeInteger(n) || n <= 0 || n > 2147483647) throw badRequest(`${name} must be a positive whole number`);
  return n;
}

/** Whole number within [min, max]. */
function int(v, name, { min = 1, max = 2147483647 } = {}) {
  const n = typeof v === 'string' && v.trim() !== '' ? Number(v) : v;
  if (typeof n !== 'number' || !Number.isInteger(n) || n < min || n > max) {
    throw badRequest(`${name} must be a whole number from ${min} to ${max}`);
  }
  return n;
}

/** Trimmed string with a length limit. Returns null when optional and missing. */
function str(v, name, { min = 1, max = 200, required = true } = {}) {
  if (v == null || (typeof v === 'string' && v.trim() === '' && !required)) {
    if (required) throw badRequest(`${name} is required`);
    return null;
  }
  if (typeof v !== 'string') throw badRequest(`${name} must be text`);
  const s = v.trim();
  if (s.length < min) throw badRequest(min <= 1 ? `${name} is required` : `${name} must be at least ${min} characters`);
  if (s.length > max) throw badRequest(`${name} must be at most ${max} characters`);
  return s;
}

function bool(v, name) {
  if (v == null) return null;
  if (typeof v !== 'boolean') throw badRequest(`${name} must be true or false`);
  return v;
}

/** Optional YYYY-MM-DD that must be a real date. */
function date(v, name, { required = false } = {}) {
  if (v == null || v === '') {
    if (required) throw badRequest(`${name} is required (YYYY-MM-DD)`);
    return null;
  }
  if (!time.isValidDate(v)) throw badRequest(`${name} must be a real date as YYYY-MM-DD`);
  return v;
}

/** A date no further ahead than `days` from today (IST). */
function notTooFar(d, name, days) {
  if (d && d > time.addDays(time.istDate(), days)) throw badRequest(`${name} can be at most ${days} days ahead`);
  return d;
}

/** YYYY-MM with a real month. Defaults to the current IST month. */
function month(v) {
  const m = v == null || v === '' ? time.istDate().slice(0, 7) : String(v);
  if (!/^(20\d\d)-(0[1-9]|1[0-2])$/.test(m)) throw badRequest('month must be YYYY-MM, for example 2026-12');
  return m;
}

/** Indian mobile number: 10 digits starting 6-9, with an optional +91 / 0 prefix. */
function phone(v) {
  const digits = String(v ?? '').replace(/[\s\-()]/g, '');
  const m = /^(?:\+?91|0)?([6-9]\d{9})$/.exec(digits);
  if (!m) throw badRequest('Enter a valid 10 digit mobile number');
  return m[1];
}

function latLng(lat, lng) {
  if (lat == null && lng == null) return [null, null];
  if (typeof lat !== 'number' || typeof lng !== 'number' || Math.abs(lat) > 90 || Math.abs(lng) > 180) {
    throw badRequest('lat and lng must be numbers (lat -90 to 90, lng -180 to 180)');
  }
  return [lat, lng];
}

/** Array of unique positive ids, at most `max` long. */
function idList(v, name, { max = 500 } = {}) {
  if (!Array.isArray(v) || v.length > max || !v.every((x) => Number.isSafeInteger(x) && x > 0)) {
    throw badRequest(`${name} must be an array of at most ${max} ids`);
  }
  if (new Set(v).size !== v.length) throw badRequest(`${name} has the same id twice`);
  return v;
}

module.exports = { id, int, str, bool, date, notTooFar, month, phone, latLng, idList };
