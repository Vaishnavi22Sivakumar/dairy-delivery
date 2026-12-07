// An error with an HTTP status and a stable code the apps can switch on.
class AppError extends Error {
  constructor(status, code, message, details) {
    super(message);
    this.status = status;
    this.code = code;
    this.details = details;
  }
}

const badRequest = (msg, details) => new AppError(400, 'bad_request', msg, details);
const notFound = (msg = 'Not found') => new AppError(404, 'not_found', msg);
const forbidden = (msg = 'Forbidden') => new AppError(403, 'forbidden', msg);
const conflict = (code, msg, details) => new AppError(409, code, msg, details);

// Wrap async route handlers so thrown errors reach the error middleware.
const ah = (fn) => (req, res, next) => Promise.resolve(fn(req, res, next)).catch(next);

module.exports = { AppError, badRequest, notFound, forbidden, conflict, ah };
