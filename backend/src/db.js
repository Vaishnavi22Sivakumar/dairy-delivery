// Postgres pool + a small transaction helper.
const { Pool, types } = require('pg');
const config = require('./config');

// Return DATE columns as plain 'YYYY-MM-DD' strings. Without this, pg turns
// them into JS Dates at local midnight, which silently shifts days across
// time zones. All our business dates are IST calendar dates.
types.setTypeParser(1082, (v) => v);
// BIGINT (used for money in paise) as JS number. Safe below 2^53.
types.setTypeParser(20, (v) => Number(v));

const pool = new Pool({
  connectionString: config.databaseUrl,
  ssl: config.databaseSsl ? { rejectUnauthorized: false } : false,
  max: 10,
});

/**
 * Run fn(client) inside BEGIN/COMMIT. Rolls back on any error.
 * Everything that moves money goes through here.
 */
async function withTransaction(fn) {
  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    const result = await fn(client);
    await client.query('COMMIT');
    return result;
  } catch (err) {
    await client.query('ROLLBACK');
    throw err;
  } finally {
    client.release();
  }
}

module.exports = { pool, query: (text, params) => pool.query(text, params), withTransaction };
