const db = require('../db');

const DEFAULTS = { order_cutoff: '20:00', rider_lockout: '07:00', low_balance_days: '2' };

async function getSettings(client = db) {
  const { rows } = await client.query('SELECT key, value FROM settings');
  const s = { ...DEFAULTS };
  for (const r of rows) s[r.key] = r.value;
  return { orderCutoff: s.order_cutoff, riderLockout: s.rider_lockout, lowBalanceDays: Number(s.low_balance_days) };
}

async function updateSetting(key, value, client = db) {
  await client.query(
    'INSERT INTO settings (key, value) VALUES ($1, $2) ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value',
    [key, String(value)],
  );
}

module.exports = { getSettings, updateSetting };
