// The only code that changes a wallet balance.
//
// Two guarantees:
//  1. Each money movement has an idempotency key ('delivery:42', 'razorpay:order_X').
//     The UNIQUE constraint on that key means replaying the same event is a no-op.
//  2. We lock the customer row (SELECT ... FOR UPDATE) first, so two requests for
//     the same customer run one after the other and the balance can't race.
const { badRequest } = require('../lib/errors');

/**
 * Apply one ledger entry inside an existing transaction.
 * amount: paise, positive = credit, negative = debit.
 * Returns { applied: true, tx } or { applied: false, duplicate: true, tx: existingTx }.
 */
async function applyWalletTx(client, { customerId, amount, type, description, key, meta = {}, allowNegative = true }) {
  if (!Number.isInteger(amount) || amount === 0) throw badRequest('Amount must be a non-zero whole number of paise');

  const { rows: [cust] } = await client.query(
    'SELECT wallet_balance FROM customers WHERE user_id = $1 FOR UPDATE', [customerId],
  );
  if (!cust) throw badRequest('Unknown customer');

  // Already applied? Return the original entry instead of applying it again.
  const { rows: [existing] } = await client.query(
    'SELECT * FROM wallet_transactions WHERE idempotency_key = $1', [key],
  );
  if (existing) return { applied: false, duplicate: true, tx: existing };

  const balanceAfter = cust.wallet_balance + amount;
  if (!allowNegative && balanceAfter < 0) throw badRequest('Insufficient wallet balance');

  const { rows: [tx] } = await client.query(
    `INSERT INTO wallet_transactions (customer_id, amount, type, description, idempotency_key, balance_after, meta)
     VALUES ($1, $2, $3, $4, $5, $6, $7)
     ON CONFLICT (idempotency_key) DO NOTHING
     RETURNING *`,
    [customerId, amount, type, description, key, balanceAfter, meta],
  );
  // Belt and braces: the unique index is the final word even if the check above raced.
  if (!tx) {
    const { rows: [dup] } = await client.query('SELECT * FROM wallet_transactions WHERE idempotency_key = $1', [key]);
    return { applied: false, duplicate: true, tx: dup };
  }

  await client.query('UPDATE customers SET wallet_balance = $1 WHERE user_id = $2', [balanceAfter, customerId]);
  return { applied: true, tx };
}

module.exports = { applyWalletTx };
