const jwt = require('jsonwebtoken');
const config = require('../config');
const { AppError } = require('../lib/errors');
const db = require('../db');

function signToken(user) {
  return jwt.sign({ sub: user.id, role: user.role }, config.jwtSecret, { expiresIn: '30d' });
}

/** Require a valid Bearer token, and optionally one of the given roles. */
function requireAuth(...roles) {
  return (req, _res, next) => {
    const header = req.headers.authorization || '';
    const token = header.startsWith('Bearer ') ? header.slice(7) : null;
    if (!token) return next(new AppError(401, 'unauthenticated', 'Sign in first'));
    try {
      const payload = jwt.verify(token, config.jwtSecret);
      req.user = { id: payload.sub, role: payload.role };
    } catch {
      return next(new AppError(401, 'unauthenticated', 'Session expired, sign in again'));
    }
    // The token may outlive the account or an old role, so check the user as stored now.
    return db.query('SELECT role FROM users WHERE id = $1', [req.user.id]).then(({ rows: [u] }) => {
      if (!u) return next(new AppError(401, 'unauthenticated', 'This account no longer exists, sign in again'));
      req.user.role = u.role;
      if (roles.length && !roles.includes(u.role)) return next(new AppError(403, 'forbidden', 'Not allowed for your role'));
      return next();
    }, next);
  };
}

module.exports = { signToken, requireAuth };
