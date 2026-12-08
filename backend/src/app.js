const express = require('express');
const cors = require('cors');
const helmet = require('helmet');
const morgan = require('morgan');
const { AppError } = require('./lib/errors');

function createApp() {
  const app = express();
  app.use(helmet());
  app.use(cors());
  if (process.env.NODE_ENV !== 'test') app.use(morgan('tiny'));

  // Razorpay webhooks are verified against the raw body, so keep it.
  app.use(express.json({
    limit: '1mb',
    verify: (req, _res, buf) => { req.rawBody = buf; },
  }));

  app.get('/health', (_req, res) => res.json({ ok: true, serverTime: new Date().toISOString() }));

  app.use('/auth', require('./routes/auth'));
  app.use('/me', require('./routes/consumer'));
  app.use('/payments', require('./routes/payments'));
  app.use('/rider', require('./routes/rider'));
  app.use('/admin', require('./routes/admin'));

  // Unknown route
  app.use((_req, res) => res.status(404).json({ error: { code: 'not_found', message: 'Route not found' } }));

  // Central error handler: AppErrors carry their own status and code.
  // eslint-disable-next-line no-unused-vars
  app.use((err, _req, res, _next) => {
    if (err instanceof AppError) {
      return res.status(err.status).json({ error: { code: err.code, message: err.message, details: err.details } });
    }
    const send = (status, code, message) => res.status(status).json({ error: { code, message } });
    // Body that isn't valid JSON, or is too big (express.json errors).
    if (err.type === 'entity.parse.failed') return send(400, 'invalid_json', 'The request body is not valid JSON');
    if (err.type === 'entity.too.large') return send(413, 'too_large', 'The request body is too large');
    if (err.status >= 400 && err.status < 500 && err.expose) return send(err.status, 'bad_request', err.message);
    // Postgres errors that mean the input was wrong, not that the server broke.
    switch (err.code) {
      case '22P02': case '22003': case '22007': case '22008': case '22001':
        return send(400, 'bad_request', 'One of the values is in the wrong format or out of range');
      case '23505': return send(409, 'duplicate', 'That already exists');
      case '23503': return send(400, 'bad_reference', 'It refers to something that does not exist');
      case '23502': case '23514': return send(400, 'bad_request', 'A required value is missing or not allowed');
      case '40001': case '40P01': return send(503, 'busy', 'The server was busy with the same record. Please try again.');
      case 'ECONNREFUSED': case '57P01': case '53300':
        return send(503, 'db_unavailable', 'The database is not reachable right now. Please try again in a minute.');
      default: break;
    }
    console.error(err);
    return res.status(500).json({ error: { code: 'internal', message: 'Something went wrong' } });
  });

  return app;
}

module.exports = { createApp };
