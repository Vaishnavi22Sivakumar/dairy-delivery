// In-app notifications are stored in the database; the app polls /me/notifications.
// If Firebase credentials are configured, a push is also sent through FCM.
const db = require('../db');

let messaging = null;
try {
  if (process.env.FIREBASE_SERVICE_ACCOUNT) {
    // eslint-disable-next-line global-require
    const admin = require('firebase-admin');
    admin.initializeApp({ credential: admin.credential.cert(JSON.parse(process.env.FIREBASE_SERVICE_ACCOUNT)) });
    messaging = admin.messaging();
  }
} catch (e) {
  console.warn('FCM disabled:', e.message);
}

async function notify(client, userId, title, body) {
  await client.query('INSERT INTO notifications (user_id, title, body) VALUES ($1, $2, $3)', [userId, title, body]);
  if (messaging) {
    // Push is best effort and must never fail the business action.
    db.query('SELECT token FROM device_tokens WHERE user_id = $1', [userId])
      .then(({ rows }) => Promise.all(rows.map((r) => messaging.send({ token: r.token, notification: { title, body } }))))
      .catch((e) => console.warn('FCM send failed:', e.message));
  }
}

module.exports = { notify };
