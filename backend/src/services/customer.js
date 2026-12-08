// Read helpers shared by consumer and admin routes.
const db = require('../db');
const time = require('../lib/time');
const { buildCustomerOrder, averageDailyCost } = require('../lib/schedule');
const { getSettings } = require('./settings');

async function loadCustomerPlan(customerId, client = db) {
  const [subs, pauses, addons, products] = await Promise.all([
    client.query('SELECT * FROM subscriptions WHERE customer_id = $1 ORDER BY id', [customerId]),
    client.query('SELECT * FROM pauses WHERE customer_id = $1 ORDER BY from_date', [customerId]),
    client.query('SELECT * FROM addons WHERE customer_id = $1', [customerId]),
    client.query('SELECT * FROM products'),
  ]);
  return {
    subscriptions: subs.rows,
    pauses: pauses.rows,
    addons: addons.rows,
    products: Object.fromEntries(products.rows.map((p) => [p.id, p])),
  };
}

/** Planned items for a future (unlocked) date, priced at today's prices. */
function plannedOrder(plan, date) {
  const order = buildCustomerOrder({ ...plan, date });
  const items = order.items.map((it) => {
    const p = plan.products[it.product_id];
    return { ...it, name: p.name, unit: p.unit, unit_price: p.price };
  });
  return { ...order, items, total: items.reduce((s, it) => s + it.unit_price * it.quantity, 0) };
}

/** Low balance: warn when the wallet covers fewer than N days of the subscription. */
async function walletHealth(customerId, client = db) {
  const s = await getSettings(client);
  const plan = await loadCustomerPlan(customerId, client);
  const { rows: [c] } = await client.query('SELECT wallet_balance, payment_mode FROM customers WHERE user_id = $1', [customerId]);
  const today = time.istDate();
  const active = plan.subscriptions.filter((sub) => !sub.end_date || sub.end_date >= today);
  const prices = Object.fromEntries(Object.values(plan.products).map((p) => [p.id, p.price]));
  const dailyCost = averageDailyCost(active, prices, time.addDays(today, 1));
  const daysCovered = dailyCost > 0 ? Math.floor(c.wallet_balance / dailyCost) : null;
  const cod = c.payment_mode === 'cod';
  // Cash-on-delivery customers pay the rider, so a low wallet is not a warning; a negative one is money due.
  const low = !cod && dailyCost > 0 && c.wallet_balance < dailyCost * s.lowBalanceDays;
  return {
    balance: c.wallet_balance,
    paymentMode: c.payment_mode,
    cashDue: cod && c.wallet_balance < 0 ? -c.wallet_balance : 0,
    dailyCost,
    daysCovered,
    lowBalance: low,
    warning: low ? `Your balance covers less than ${s.lowBalanceDays} days of deliveries. Recharge to avoid missing milk.` : null,
  };
}

module.exports = { loadCustomerPlan, plannedOrder, walletHealth };
