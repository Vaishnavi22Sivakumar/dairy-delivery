// Applies db/schema.sql. `--reset` drops everything first (dev/seed only).
const fs = require('fs');
const path = require('path');
const { pool } = require('../src/db');

async function migrate({ reset = false } = {}) {
  if (reset) {
    await pool.query('DROP SCHEMA public CASCADE; CREATE SCHEMA public;');
  }
  const sql = fs.readFileSync(path.join(__dirname, '..', 'db', 'schema.sql'), 'utf8');
  await pool.query(sql);
}

if (require.main === module) {
  migrate({ reset: process.argv.includes('--reset') })
    .then(() => { console.log('Migration done'); return pool.end(); })
    .catch((e) => { console.error(e); process.exit(1); });
}

module.exports = { migrate };
