// Phone + OTP sign-in. The OTP is a fixed mock code (MOCK_OTP, default 123456).
// Unknown numbers are signed up as new consumers. Riders and admins are created by the admin / seed.
const express = require('express');
const db = require('../db');
const config = require('../config');
const { signToken } = require('../middleware/auth');
const { ah, AppError } = require('../lib/errors');
const v = require('../lib/validate');

const router = express.Router();

// Simple in-memory brake on OTP guessing: 10 wrong codes per number per 15 minutes.
const WINDOW_MS = 15 * 60 * 1000;
const MAX_WRONG = 10;
const wrong = new Map();
function tooManyWrong(phone, now = Date.now()) {
  const w = wrong.get(phone);
  if (!w || now - w.first > WINDOW_MS) return false;
  return w.count >= MAX_WRONG;
}
function recordWrong(phone, now = Date.now()) {
  const w = wrong.get(phone);
  if (!w || now - w.first > WINDOW_MS) wrong.set(phone, { first: now, count: 1 });
  else w.count += 1;
}

router.post('/otp/request', ah(async (req, res) => {
  v.phone(req.body.phone);
  // A real app would send an SMS here.
  res.json({ ok: true, message: 'OTP sent', hint: 'Test mode: the OTP is always the mock code in the README' });
}));

router.post('/otp/verify', ah(async (req, res) => {
  const phone = v.phone(req.body.phone);
  const otp = String(req.body.otp ?? '').trim();
  if (!/^\d{6}$/.test(otp)) throw new AppError(400, 'bad_request', 'Enter the 6 digit code');
  if (tooManyWrong(phone)) throw new AppError(429, 'too_many_attempts', 'Too many wrong codes. Wait 15 minutes and try again.');
  if (otp !== config.mockOtp) {
    recordWrong(phone);
    throw new AppError(401, 'invalid_otp', 'Wrong OTP');
  }
  wrong.delete(phone);
  const name = v.str(req.body.name, 'name', { max: 60, required: false }) || '';

  let { rows: [user] } = await db.query('SELECT * FROM users WHERE phone = $1', [phone]);
  let isNew = false;
  if (!user) {
    user = await db.withTransaction(async (client) => {
      // ON CONFLICT: two taps on Verify at once must not create the account twice.
      const { rows: [u] } = await client.query(
        `INSERT INTO users (phone, name, role) VALUES ($1, $2, 'consumer') ON CONFLICT (phone) DO NOTHING RETURNING *`, [phone, name],
      );
      if (!u) return null;
      await client.query('INSERT INTO customers (user_id) VALUES ($1)', [u.id]);
      return u;
    });
    isNew = Boolean(user);
    if (!user) ({ rows: [user] } = await db.query('SELECT * FROM users WHERE phone = $1', [phone]));
  }
  res.json({ token: signToken(user), user: { id: user.id, name: user.name, phone: user.phone, role: user.role }, isNew });
}));

module.exports = router;
