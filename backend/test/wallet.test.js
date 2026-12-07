const { test, before, after } = require('node:test');
const assert = require('node:assert/strict');
const { db, resetDb, fixture } = require('./helpers/db');
const { applyWalletTx } = require('../src/services/wallet');

let f;
before(async () => { await resetDb(); f = await fixture({ balance: 0 }); });
after(() => db.pool.end());

const balance = async () => (await db.query('SELECT wallet_balance FROM customers WHERE user_id = $1', [f.customerId])).rows[0].wallet_balance;
const tx = (amount, key) => db.withTransaction((c) => applyWalletTx(c, {
  customerId: f.customerId, amount, type: amount > 0 ? 'recharge' : 'delivery', description: 't', key,
}));

test('credit and debit update the balance and the ledger', async () => {
  await tx(50000, 'r1');
  await tx(-7000, 'd1');
  assert.equal(await balance(), 43000);
  const { rows } = await db.query('SELECT balance_after FROM wallet_transactions WHERE customer_id = $1 ORDER BY id', [f.customerId]);
  assert.deepEqual(rows.map((r) => r.balance_after), [50000, 43000]);
});

test('the same deduction applied twice charges once', async () => {
  const first = await tx(-3500, 'delivery:dup');
  const second = await tx(-3500, 'delivery:dup');
  assert.equal(first.applied, true);
  assert.equal(second.applied, false);
  assert.equal(second.duplicate, true);
  assert.equal(await balance(), 39500);
});

test('20 parallel requests with the same key still charge once', async () => {
  const before = await balance();
  const results = await Promise.all(Array.from({ length: 20 }, () => tx(-1000, 'delivery:race')));
  assert.equal(results.filter((r) => r.applied).length, 1);
  assert.equal(await balance(), before - 1000);
});

test('parallel different deductions never lose an update', async () => {
  const before = await balance();
  await Promise.all(Array.from({ length: 10 }, (_, i) => tx(-100, `delivery:p${i}`)));
  assert.equal(await balance(), before - 1000);
  const { rows: [sum] } = await db.query('SELECT SUM(amount)::bigint AS s FROM wallet_transactions WHERE customer_id = $1', [f.customerId]);
  assert.equal(sum.s, await balance()); // balance always equals the ledger sum
});

test('admin-style debit can refuse to go negative', async () => {
  await assert.rejects(db.withTransaction((c) => applyWalletTx(c, {
    customerId: f.customerId, amount: -99999999, type: 'admin_debit', description: 't', key: 'neg', allowNegative: false,
  })), /Insufficient/);
});
