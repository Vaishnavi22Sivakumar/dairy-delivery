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
    console.error(err);
    return res.status(500).json({ error: { code: 'internal', message: 'Something went wrong' } });
  });

  return app;
}

module.exports = { createApp };
