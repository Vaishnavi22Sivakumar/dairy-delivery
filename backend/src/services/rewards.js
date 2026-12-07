// Streaks and milestone rewards, always computed from the server's own delivery rows.
const { currentStreak, newMilestones, MILESTONES } = require('../lib/streak');
const { applyWalletTx } = require('./wallet');
const { notify } = require('./notify');

async function streakFor(client, customerId) {
  const { rows } = await client.query(
    `SELECT delivery_date AS date, status, reason FROM deliveries
     WHERE customer_id = $1 ORDER BY delivery_date DESC LIMIT 200`, [customerId],
  );
  return currentStreak(rows);
}

/**
 * Called inside the same transaction that marks a delivery Delivered.
 * The milestone_rewards primary key (customer, milestone) and the wallet
 * idempotency key both stop a reward from being paid twice.
 */
async function awardMilestones(client, customerId) {
  const streak = await streakFor(client, customerId);
  const { rows } = await client.query('SELECT milestone FROM milestone_rewards WHERE customer_id = $1', [customerId]);
  const awarded = [];
  for (const m of newMilestones(streak, rows.map((r) => r.milestone))) {
    const ins = await client.query(
      `INSERT INTO milestone_rewards (customer_id, milestone, reward) VALUES ($1, $2, $3)
       ON CONFLICT DO NOTHING RETURNING milestone`, [customerId, m.days, m.reward],
    );
    if (!ins.rows.length) continue;
    await applyWalletTx(client, {
      customerId, amount: m.reward, type: 'reward',
      description: `${m.days}-day streak reward: ${m.label}`,
      key: `milestone:${customerId}:${m.days}`, meta: { milestone: m.days },
    });
    await notify(client, customerId, `🏅 ${m.badge}!`, `${m.days}-day delivery streak. ${m.label} added to your wallet.`);
    awarded.push(m.days);
  }
  return { streak, awarded };
}

async function badgesFor(client, customerId) {
  const { rows } = await client.query('SELECT milestone, created_at FROM milestone_rewards WHERE customer_id = $1', [customerId]);
  const earned = Object.fromEntries(rows.map((r) => [r.milestone, r.created_at]));
  return MILESTONES.map((m) => ({ ...m, earned: Boolean(earned[m.days]), earnedAt: earned[m.days] || null }));
}

module.exports = { streakFor, awardMilestones, badgesFor };
