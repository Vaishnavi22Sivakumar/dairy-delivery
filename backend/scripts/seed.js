// Seed data: 7 products, 20 customers, 2 riders, 1 admin, offers, and 7 days of history.
// Dates are relative to "today" in IST, so the seed always looks fresh.
// Run: npm run reset   (drops all data, recreates the schema, seeds)
const db = require('../src/db');
const time = require('../src/lib/time');
const { migrate } = require('./migrate');
const { applyWalletTx } = require('../src/services/wallet');
const { buildCustomerOrder } = require('../src/lib/schedule');
const { MILESTONES, currentStreak } = require('../src/lib/streak');

const PRODUCTS = [
  ['Cow Milk', '500 ml', 3500, 'milk'],
  ['Buffalo Milk', '500 ml', 4000, 'milk'],
  ['Toned Milk', '1 L', 6000, 'milk'],
  ['Fresh Curd', '400 g', 4500, 'curd'],
  ['Malai Paneer', '200 g', 9000, 'paneer'],
  ['Desi Ghee', '500 ml', 35000, 'ghee'],
  ['White Butter', '100 g', 5500, 'butter'],
];

// Dummy people and addresses around Indiranagar / Domlur, Bengaluru.
const NAMES = ['Aarav Shah', 'Diya Rao', 'Kabir Nair', 'Meera Iyer', 'Rohan Gupta', 'Ananya Das', 'Vikram Reddy',
  'Isha Kulkarni', 'Arjun Menon', 'Sneha Pillai', 'Karthik Bhat', 'Pooja Hegde', 'Rahul Verma', 'Nisha Jain',
  'Aditya Joshi', 'Priya Krishnan', 'Siddharth Rao', 'Lakshmi Sundar', 'Farhan Ali', 'Tara Mehta'];
const INSTRUCTIONS = ['Ring the bell', 'Leave at the door', 'Hang the bag on the gate', 'Do not ring, baby sleeping', 'Leave with security'];

async function seed() {
  await migrate({ reset: true });
  const today = time.istDate();
  const q = (text, params) => db.query(text, params);

  // People
  await q(`INSERT INTO users (phone, name, role) VALUES ('9000000001', 'Admin', 'admin')`);
  const riders = [];
  for (const [phone, name] of [['9000000011', 'Ravi (Route A)'], ['9000000012', 'Suresh (Route B)']]) {
    const { rows: [r] } = await q(`INSERT INTO users (phone, name, role) VALUES ($1, $2, 'rider') RETURNING id`, [phone, name]);
    riders.push(r.id);
  }

  const productIds = [];
  for (const [name, unit, price, category] of PRODUCTS) {
    const { rows: [p] } = await q('INSERT INTO products (name, unit, price, category) VALUES ($1, $2, $3, $4) RETURNING id', [name, unit, price, category]);
    productIds.push(p.id);
  }
  await q(`INSERT INTO products (name, unit, price, category, is_active) VALUES ('Flavoured Milk', '200 ml', 2500, 'milk', false)`);

  // Offers
  await q(`INSERT INTO offers (name, description, type, value, category, eligibility, usage_limit, starts_at)
           VALUES ('Milk at ₹1 for 7 days', 'New subscribers pay ₹1 per milk packet for their first 7 deliveries',
                   'intro_price', 100, 'milk', 'new_customers', 7, $1)`, [time.addDays(today, -30)]);
  await q(`INSERT INTO offers (name, description, type, value, min_amount, eligibility, usage_limit, starts_at, ends_at)
           VALUES ('₹100 bonus on ₹2,000', 'Recharge ₹2,000 or more and get ₹100 extra, once per customer',
                   'recharge_bonus', 10000, 200000, 'all', 1, $1, $2)`, [time.addDays(today, -30), time.addDays(today, 60)]);

  const customers = [];
  for (let i = 0; i < 20; i += 1) {
    const phone = `91000000${String(i + 1).padStart(2, '0')}`;
    const { rows: [u] } = await q(`INSERT INTO users (phone, name, role) VALUES ($1, $2, 'consumer') RETURNING id`, [phone, NAMES[i]]);
    const riderIdx = i < 10 ? 0 : 1;
    await q(
      `INSERT INTO customers (user_id, address, lat, lng, delivery_instructions, rider_id, route_order)
       VALUES ($1, $2, $3, $4, $5, $6, $7)`,
      [u.id, `#${100 + i * 7}, ${riderIdx === 0 ? `${(i % 10) + 1}th Cross, HAL 2nd Stage, Indiranagar` : `${(i % 10) + 1}th Main, Domlur Layout`}, Bengaluru 5600${riderIdx === 0 ? '38' : '71'}`,
        12.9719 + (riderIdx === 0 ? 0.004 : -0.01) + (i % 10) * 0.0011, 77.6412 + (i % 10) * 0.0013,
        INSTRUCTIONS[i % INSTRUCTIONS.length], riders[riderIdx], (i % 10) + 1],
    );
    customers.push(u.id);
  }

  // Subscriptions. Customer 20 is brand new: starts today, so the intro offer applies.
  const start = time.addDays(today, -30);
  const [cow, buffalo, toned, curd] = productIds;
  for (let i = 0; i < 20; i += 1) {
    const c = customers[i];
    if (i === 19) {
      await q(`INSERT INTO subscriptions (customer_id, product_id, quantity, frequency, start_date) VALUES ($1, $2, 2, 'daily', $3)`, [c, cow, today]);
      continue;
    }
    const milk = [cow, buffalo, toned][i % 3];
    const freq = i % 7 === 3 ? 'alternate' : 'daily';
    await q(`INSERT INTO subscriptions (customer_id, product_id, quantity, frequency, start_date) VALUES ($1, $2, $3, $4, $5)`,
      [c, milk, (i % 2) + 1, freq, start]);
    if (i % 4 === 0) {
      await q(`INSERT INTO subscriptions (customer_id, product_id, quantity, frequency, weekdays, start_date)
               VALUES ($1, $2, 1, 'weekdays', '{0,3,6}', $3)`, [c, curd, start]);
    }
  }
  // Customer 6 is on vacation for 3 days of the last week; customer 9 skipped yesterday.
  await q(`INSERT INTO pauses (customer_id, from_date, to_date, kind) VALUES ($1, $2, $3, 'vacation')`,
    [customers[5], time.addDays(today, -5), time.addDays(today, -3)]);
  await q(`INSERT INTO pauses (customer_id, from_date, to_date, kind) VALUES ($1, $2, $2, 'skip')`,
    [customers[8], time.addDays(today, -1)]);

  // Opening wallet recharges (dated before the history window).
  const opening = time.istInstant(time.addDays(today, -8), '09:00');
  // Customer 19 (9100000019) pays cash on delivery: no recharge, the rider collects cash.
  const COD = 18;
  await q(`UPDATE customers SET payment_mode = 'cod' WHERE user_id = $1`, [customers[COD]]);
  for (let i = 0; i < 20; i += 1) {
    if (i === COD) continue;
    // Customer 4 is deliberately low on balance to show the warning.
    const amount = i === 3 ? 27500 : (i === 19 ? 50000 : 150000 + (i % 5) * 50000);
    await db.withTransaction((client) => applyWalletTx(client, {
      customerId: customers[i], amount, type: 'recharge',
      description: 'Wallet recharge (seed)', key: `seed:recharge:${customers[i]}`,
    }));
    await q('UPDATE wallet_transactions SET created_at = $2 WHERE idempotency_key = $1', [`seed:recharge:${customers[i]}`, opening]);
  }

  // 7 days of history, written as if each day was locked and delivered.
  const { rows: subs } = await q('SELECT * FROM subscriptions');
  const { rows: pauses } = await q('SELECT * FROM pauses');
  const prices = Object.fromEntries((await q('SELECT id, price FROM products')).rows.map((p) => [p.id, p.price]));
  const notDelivered = { [`${customers[2]}:-3`]: 'customer_unavailable', [`${customers[12]}:-2`]: 'gate_locked', [`${customers[15]}:-7`]: 'customer_unavailable' };
  const missed = { [`${customers[17]}:-4`]: true };

  for (let back = 7; back >= 1; back -= 1) {
    const date = time.addDays(today, -back);
    for (let i = 0; i < 19; i += 1) {
      const c = customers[i];
      const order = buildCustomerOrder({
        subscriptions: subs.filter((s) => s.customer_id === c), pauses: pauses.filter((p) => p.customer_id === c), addons: [], date,
      });
      if (!order.items.length && !order.skipped) continue;
      const amount = order.items.reduce((s, it) => s + prices[it.product_id] * it.quantity, 0);
      let status = order.skipped ? 'skipped' : 'delivered';
      let reason = order.skipped ? order.skipKind : null;
      if (notDelivered[`${c}:-${back}`]) { status = 'not_delivered'; reason = notDelivered[`${c}:-${back}`]; }
      if (missed[`${c}:-${back}`]) { status = 'not_delivered'; reason = 'missed_delivery_window'; }
      const eventAt = time.istInstant(date, `0${5 + (i % 2)}:${String(10 + (i % 10) * 4).padStart(2, '0')}`);
      const { rows: [d] } = await q(
        `INSERT INTO deliveries (delivery_date, customer_id, rider_id, route_order, status, reason, amount, event_at, synced_at, proof_lat, proof_lng)
         SELECT $1, $2, rider_id, route_order, $3, $4, $5, $6, $6, lat, lng FROM customers WHERE user_id = $2 RETURNING id`,
        [date, c, status, reason, status === 'skipped' ? 0 : amount, status === 'delivered' || status === 'not_delivered' ? eventAt : null],
      );
      for (const it of order.items) {
        await q('INSERT INTO delivery_items (delivery_id, product_id, quantity, unit_price, source) VALUES ($1, $2, $3, $4, $5)',
          [d.id, it.product_id, it.quantity, prices[it.product_id], it.source]);
      }
      if (status === 'delivered') {
        await db.withTransaction((client) => applyWalletTx(client, {
          customerId: c, amount: -amount, type: 'delivery', description: `Delivery on ${date}`, key: `delivery:${d.id}`,
        }));
        await q('UPDATE wallet_transactions SET created_at = $2 WHERE idempotency_key = $1', [`delivery:${d.id}`, eventAt]);
        // COD customer pays the rider every other day for two days of milk.
        if (i === COD && back % 2 === 0) {
          const cash = amount * 2;
          await db.withTransaction((client) => applyWalletTx(client, {
            customerId: c, amount: cash, type: 'cash', description: `Cash paid to rider on ${date}`, key: `cash:${d.id}`,
            meta: { delivery_id: d.id },
          }));
          await q('UPDATE wallet_transactions SET created_at = $2 WHERE idempotency_key = $1', [`cash:${d.id}`, eventAt]);
          await q('UPDATE deliveries SET cash_collected = $2 WHERE id = $1', [d.id, cash]);
        }
      }
    }
    await q('INSERT INTO locked_days (delivery_date, swept_at) VALUES ($1, now())', [date]);
  }

  // Milestones already reached by the seeded history (7-day streaks).
  for (const c of customers) {
    const { rows } = await q('SELECT delivery_date AS date, status, reason FROM deliveries WHERE customer_id = $1', [c]);
    const streak = currentStreak(rows);
    for (const m of MILESTONES.filter((x) => streak >= x.days)) {
      await q('INSERT INTO milestone_rewards (customer_id, milestone, reward) VALUES ($1, $2, $3)', [c, m.days, m.reward]);
      await db.withTransaction((client) => applyWalletTx(client, {
        customerId: c, amount: m.reward, type: 'reward', description: `${m.days}-day streak reward: ${m.label}`, key: `milestone:${c}:${m.days}`,
      }));
    }
  }

  // Two open complaints for the admin queue: a spoilt packet with a photo, and a missed delivery.
  const yesterday = time.addDays(today, -1);
  const complaintOn = async (c, type, description, photo) => {
    const { rows: [d] } = await q(`SELECT id FROM deliveries WHERE customer_id = $1 AND delivery_date = $2 AND status = 'delivered'`, [c, yesterday]);
    if (d) {
      await q(`INSERT INTO complaints (customer_id, delivery_id, type, description, photo, photo_mime) VALUES ($1, $2, $3, $4, $5, $6)`,
        [c, d.id, type, description, photo, photo ? 'image/png' : null]);
    }
  };
  await complaintOn(customers[1], 'spoilt', 'Milk smelled sour when I boiled it.', samplePhoto());
  await complaintOn(customers[6], 'missed', 'App says delivered but nothing was at the door.', null);

  console.log(`Seeded for ${today} (IST). Logins: admin 9000000001, riders 9000000011 / 9000000012, customers 9100000001-9100000020. OTP 123456.`);
}

/** A small placeholder PNG (milk-white circle on blue) so the seeded complaint has a photo. */
function samplePhoto() {
  const zlib = require('zlib');
  const W = 96;
  const raw = Buffer.alloc((W * 3 + 1) * W);
  for (let y = 0; y < W; y += 1) {
    raw[y * (W * 3 + 1)] = 0;
    for (let x = 0; x < W; x += 1) {
      const inside = (x - 48) ** 2 + (y - 48) ** 2 < 30 ** 2;
      const o = y * (W * 3 + 1) + 1 + x * 3;
      [raw[o], raw[o + 1], raw[o + 2]] = inside ? [245, 240, 225] : [63, 81, 181];
    }
  }
  const chunk = (type, data) => {
    const len = Buffer.alloc(4); len.writeUInt32BE(data.length);
    const td = Buffer.concat([Buffer.from(type), data]);
    const crc = Buffer.alloc(4); crc.writeUInt32BE(zlib.crc32(td));
    return Buffer.concat([len, td, crc]);
  };
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(W, 0); ihdr.writeUInt32BE(W, 4); ihdr[8] = 8; ihdr[9] = 2;
  return Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    chunk('IHDR', ihdr), chunk('IDAT', zlib.deflateSync(raw)), chunk('IEND', Buffer.alloc(0))]);
}

if (require.main === module) {
  seed().then(() => db.pool.end()).catch((e) => { console.error(e); process.exit(1); });
}

module.exports = { seed };
