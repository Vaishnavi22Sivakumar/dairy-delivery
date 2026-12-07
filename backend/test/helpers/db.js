// Integration tests run against a real Postgres (default: local dairy_test).
// Set TEST_DATABASE_URL to point elsewhere. The schema is dropped and recreated.
process.env.DATABASE_URL = process.env.TEST_DATABASE_URL || 'postgres://postgres:postgres@localhost:5432/dairy_test';
process.env.DATABASE_SSL = 'false';
process.env.NODE_ENV = 'test';

const db = require('../../src/db');
const { migrate } = require('../../scripts/migrate');

async function resetDb() {
  await migrate({ reset: true });
}

/** Minimal fixture: one rider, one customer with a wallet, one product. */
async function fixture({ balance = 100000 } = {}) {
  const { rows: [rider] } = await db.query(`INSERT INTO users (phone, name, role) VALUES ('9000000099', 'Rider', 'rider') RETURNING id`);
  const { rows: [cust] } = await db.query(`INSERT INTO users (phone, name, role) VALUES ('9100000099', 'Cust', 'consumer') RETURNING id`);
  await db.query('INSERT INTO customers (user_id, rider_id, route_order, wallet_balance) VALUES ($1, $2, 1, $3)', [cust.id, rider.id, balance]);
  const { rows: [product] } = await db.query(`INSERT INTO products (name, unit, price, category) VALUES ('Cow Milk', '500 ml', 3500, 'milk') RETURNING id`);
  return { riderId: rider.id, customerId: cust.id, productId: product.id };
}

module.exports = { db, resetDb, fixture };
