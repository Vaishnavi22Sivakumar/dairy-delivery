// Production start: apply the schema (safe to re-run) and seed only if the database is empty.
// Lets the hosted backend set itself up on first deploy with no shell access.
const db = require('../src/db');
const { migrate } = require('./migrate');
const { seed } = require('./seed');

(async () => {
  await migrate();
  const { rows: [r] } = await db.query('SELECT COUNT(*)::int AS n FROM users');
  if (r.n === 0) {
    console.log('Empty database: seeding demo data');
    await seed();
  }
  // eslint-disable-next-line global-require
  require('../src/server');
})().catch((e) => { console.error(e); process.exit(1); });
