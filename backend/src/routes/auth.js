// Phone + OTP sign-in. The OTP is a fixed mock code (MOCK_OTP, default 123456).
// Unknown numbers are signed up as new consumers. Riders and admins are created by the admin / seed.
const express = require('express');
const db = require('../db');
const config = require('../config');
const { signToken } = require('../middleware/auth');
const { ah, badRequest, AppError } = require('../lib/errors');

const router = express.Router();
const normalizePhone = (p) => String(p || '').replace(/\D/g, '').slice(-10);

router.post('/otp/request', ah(async (req, res) => {
  const phone = normalizePhone(req.body.phone);
  if (phone.length !== 10) throw badRequest('Enter a 10 digit phone number');
  // A real app would send an SMS here.
  res.json({ ok: true, message: 'OTP sent', hint: 'Test mode: the OTP is always the mock code in the README' });
}));

router.post('/otp/verify', ah(async (req, res) => {
  const phone = normalizePhone(req.body.phone);
  if (phone.length !== 10) throw badRequest('Enter a 10 digit phone number');
  if (String(req.body.otp) !== config.mockOtp) throw new AppError(401, 'invalid_otp', 'Wrong OTP');

  let { rows: [user] } = await db.query('SELECT * FROM users WHERE phone = $1', [phone]);
  let isNew = false;
  if (!user) {
    user = await db.withTransaction(async (client) => {
      const { rows: [u] } = await client.query(
        `INSERT INTO users (phone, name, role) VALUES ($1, $2, 'consumer') RETURNING *`, [phone, req.body.name || ''],
      );
      await client.query('INSERT INTO customers (user_id) VALUES ($1)', [u.id]);
      return u;
    });
    isNew = true;
  }
  res.json({ token: signToken(user), user: { id: user.id, name: user.name, phone: user.phone, role: user.role }, isNew });
}));

module.exports = router;
