// Customer complaints about a delivery (spoilt, leaked, missed) and the admin
// queue that resolves them, optionally with a refund to the wallet.
//
// Photos: the app compresses to a small JPEG (about 1024 px, quality 70, usually
// 60 to 200 KB) and sends it as base64. We keep it in Postgres (bytea) so there
// is no file storage to set up. The size cap keeps the table small.
//
// Refunds go through applyWalletTx with the key 'complaint:<id>', so a double
// click or a retry after a timeout can never credit the customer twice.
const db = require('../db');
const time = require('../lib/time');
const { badRequest, notFound, conflict } = require('../lib/errors');
const v = require('../lib/validate');
const { applyWalletTx } = require('./wallet');
const { notify } = require('./notify');

const TYPES = ['spoilt', 'leaked', 'missed', 'other'];
const PHOTO_REQUIRED = ['spoilt', 'leaked'];
const WINDOW_DAYS = 3;                 // complain about today's delivery or the 3 days before
const MAX_PHOTO_BYTES = 400 * 1024;    // after base64 decoding

const LABELS = { spoilt: 'Spoilt milk', leaked: 'Leaking packet', missed: 'Missed delivery', other: 'Other issue' };

/**
 * Decode and check a photo. Accepts plain base64 or a data URL.
 * Only real JPEG or PNG bytes are accepted, whatever the client claims. Pure, for tests.
 */
function parsePhoto(input) {
  if (input == null || input === '') return null;
  if (typeof input !== 'string') throw badRequest('photo must be a base64 encoded JPEG or PNG');
  const b64 = input.replace(/^data:image\/[a-z]+;base64,/i, '').replace(/\s/g, '');
  if (!/^[A-Za-z0-9+/]+={0,2}$/.test(b64) || b64.length % 4 !== 0) throw badRequest('photo must be a base64 encoded JPEG or PNG');
  if (b64.length > Math.ceil(MAX_PHOTO_BYTES / 3) * 4) {
    throw badRequest(`photo is too large: keep it under ${MAX_PHOTO_BYTES / 1024} KB`);
  }
  const buf = Buffer.from(b64, 'base64');
  let mime = null;
  if (buf.length > 3 && buf[0] === 0xff && buf[1] === 0xd8 && buf[2] === 0xff) mime = 'image/jpeg';
  else if (buf.length > 8 && buf.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]))) mime = 'image/png';
  if (!mime) throw badRequest('photo must be a JPEG or PNG image');
  return { bytes: buf, mime };
}

/** Rupees (number or numeric string, up to 2 decimals, may be 0) to paise. */
function refundToPaise(val) {
  if (val == null || val === '') return 0;
  const r = typeof val === 'string' && val.trim() !== '' ? Number(val) : val;
  if (typeof r !== 'number' || !Number.isFinite(r) || r < 0) throw badRequest('refund must be an amount in rupees, 0 or more');
  if (Math.round(r * 100) !== Number((r * 100).toFixed(6))) throw badRequest('refund can have at most 2 decimal places');
  return Math.round(r * 100);
}

/** What the customer can complain about: their recent delivered or not delivered stops. */
async function recentDeliveries(customerId, now = new Date()) {
  const today = time.istDate(now);
  const { rows } = await db.query(
    `SELECT d.id, d.delivery_date, d.status, d.reason, d.amount,
       COALESCE(json_agg(json_build_object('name', p.name, 'unit', p.unit, 'quantity', di.quantity) ORDER BY p.id)
         FILTER (WHERE di.id IS NOT NULL), '[]') AS items,
       c.id AS complaint_id, c.status AS complaint_status
     FROM deliveries d
     LEFT JOIN delivery_items di ON di.delivery_id = d.id LEFT JOIN products p ON p.id = di.product_id
     LEFT JOIN complaints c ON c.delivery_id = d.id AND c.customer_id = d.customer_id
     WHERE d.customer_id = $1 AND d.delivery_date BETWEEN $2 AND $3 AND d.status IN ('delivered', 'not_delivered')
     GROUP BY d.id, c.id ORDER BY d.delivery_date DESC`,
    [customerId, time.addDays(today, -WINDOW_DAYS), today],
  );
  return rows;
}

async function createComplaint(customerId, body, now = new Date()) {
  const b = body || {};
  const deliveryId = v.id(b.delivery_id, 'delivery_id');
  if (!TYPES.includes(b.type)) throw badRequest(`type must be one of ${TYPES.join(', ')}`);
  const description = v.str(b.description, 'description', {
    min: b.type === 'other' ? 10 : 1, max: 500, required: b.type === 'other',
  }) ?? '';
  const photo = parsePhoto(b.photo);
  if (PHOTO_REQUIRED.includes(b.type) && !photo) throw badRequest(`Add a photo of the ${b.type === 'spoilt' ? 'milk' : 'packet'} so we can check it quickly`);

  const { rows: [d] } = await db.query('SELECT * FROM deliveries WHERE id = $1 AND customer_id = $2', [deliveryId, customerId]);
  if (!d) throw notFound('Delivery not found');
  const today = time.istDate(now);
  if (d.delivery_date > today || !['delivered', 'not_delivered'].includes(d.status)) {
    throw badRequest('You can raise a complaint once the delivery has been made or marked as missed');
  }
  if (d.delivery_date < time.addDays(today, -WINDOW_DAYS)) {
    throw badRequest(`Complaints can be raised up to ${WINDOW_DAYS} days after the delivery`);
  }
  if (PHOTO_REQUIRED.includes(b.type) && d.status !== 'delivered') {
    throw badRequest('This delivery was not made, so choose "Missed delivery" instead');
  }

  const { rows: [c] } = await db.query(
    `INSERT INTO complaints (customer_id, delivery_id, type, description, photo, photo_mime)
     VALUES ($1, $2, $3, $4, $5, $6) ON CONFLICT (customer_id, delivery_id) DO NOTHING
     RETURNING id, delivery_id, type, description, status, refund_amount, created_at, (photo IS NOT NULL) AS has_photo`,
    [customerId, deliveryId, b.type, description, photo && photo.bytes, photo && photo.mime],
  );
  if (!c) {
    const { rows: [existing] } = await db.query('SELECT id, status FROM complaints WHERE customer_id = $1 AND delivery_id = $2', [customerId, deliveryId]);
    throw conflict('complaint_exists', 'You have already raised a complaint for this delivery', existing);
  }
  return c;
}

async function listForCustomer(customerId) {
  const { rows } = await db.query(
    `SELECT c.id, c.delivery_id, d.delivery_date, c.type, c.description, c.status, c.refund_amount, c.resolution_note,
       c.created_at, c.resolved_at, (c.photo IS NOT NULL) AS has_photo
     FROM complaints c JOIN deliveries d ON d.id = c.delivery_id
     WHERE c.customer_id = $1 ORDER BY c.created_at DESC LIMIT 100`, [customerId],
  );
  return rows;
}

async function listForAdmin(status) {
  if (status != null && !['open', 'resolved', 'rejected', 'all'].includes(status)) {
    throw badRequest('status must be open, resolved, rejected or all');
  }
  const { rows } = await db.query(
    `SELECT c.id, c.customer_id, u.name AS customer_name, u.phone, cu.address, c.delivery_id, d.delivery_date,
       d.status AS delivery_status, d.reason AS delivery_reason, d.amount AS delivery_amount, d.proof_photo_url,
       r.name AS rider_name, c.type, c.description, c.status, c.refund_amount, c.resolution_note,
       c.created_at, c.resolved_at, (c.photo IS NOT NULL) AS has_photo
     FROM complaints c JOIN deliveries d ON d.id = c.delivery_id
     JOIN users u ON u.id = c.customer_id JOIN customers cu ON cu.user_id = c.customer_id
     LEFT JOIN users r ON r.id = d.rider_id
     WHERE ($1::text = 'all' OR c.status = $1)
     ORDER BY (c.status = 'open') DESC, c.created_at ${status === 'open' || status == null ? 'ASC' : 'DESC'} LIMIT 300`,
    [status || 'open'],
  );
  return rows;
}

/** The photo bytes, for the customer who sent it or for admin (customerId = null). */
async function photo(id, customerId = null) {
  const { rows: [c] } = await db.query(
    'SELECT photo, photo_mime FROM complaints WHERE id = $1 AND ($2::int IS NULL OR customer_id = $2)', [id, customerId],
  );
  if (!c || !c.photo) throw notFound('Photo not found');
  return c;
}

/**
 * Close a complaint: resolve (with an optional refund) or reject (with a reason).
 * The refund can't exceed what that delivery charged. Repeating the same request
 * returns the stored result; a different decision on a closed complaint is a 409.
 */
async function resolveComplaint(adminId, rawId, body) {
  const id = v.id(rawId, 'complaint id');
  const b = body || {};
  if (!['resolve', 'reject'].includes(b.action)) throw badRequest('action must be resolve or reject');
  const refund = b.action === 'resolve' ? refundToPaise(b.refund) : 0;
  if (b.action === 'reject' && b.refund != null && refundToPaise(b.refund) > 0) throw badRequest('A rejected complaint cannot have a refund');
  const note = v.str(b.note, 'note', { min: b.action === 'reject' ? 3 : 1, max: 300, required: b.action === 'reject' });
  const newStatus = b.action === 'resolve' ? 'resolved' : 'rejected';

  return db.withTransaction(async (client) => {
    const { rows: [c] } = await client.query(
      `SELECT c.*, d.amount AS delivery_amount, d.status AS delivery_status, d.delivery_date
       FROM complaints c JOIN deliveries d ON d.id = c.delivery_id WHERE c.id = $1 FOR UPDATE OF c`, [id],
    );
    if (!c) throw notFound('Complaint not found');
    const summary = (row) => ({
      id: row.id, status: row.status, refund_amount: row.refund_amount, resolution_note: row.resolution_note, resolved_at: row.resolved_at,
    });

    if (c.status !== 'open') {
      if (c.status === newStatus && c.refund_amount === refund) return { ...summary(c), already: true };
      throw conflict('already_closed', `This complaint was already ${c.status}`, summary(c));
    }

    // Only money actually taken for that delivery can be given back.
    const charged = c.delivery_status === 'delivered' ? c.delivery_amount : 0;
    if (refund > charged) {
      throw badRequest(charged
        ? `Refund can be at most ₹${(charged / 100).toFixed(2)}, the amount charged for that delivery`
        : 'Nothing was charged for this delivery, so there is nothing to refund');
    }

    let transaction = null;
    if (refund > 0) {
      const r = await applyWalletTx(client, {
        customerId: c.customer_id, amount: refund, type: 'refund',
        description: `Refund: ${LABELS[c.type]} on ${c.delivery_date}`, key: `complaint:${c.id}`,
        meta: { complaint_id: c.id, delivery_id: c.delivery_id, admin_id: adminId },
      });
      transaction = r.tx;
    }
    const { rows: [updated] } = await client.query(
      `UPDATE complaints SET status = $2, refund_amount = $3, resolution_note = $4, resolved_by = $5, resolved_at = now()
       WHERE id = $1 RETURNING *`, [c.id, newStatus, refund, note, adminId],
    );
    const title = newStatus === 'resolved' ? 'Complaint resolved' : 'Complaint closed';
    const msg = newStatus === 'resolved'
      ? `${LABELS[c.type]} on ${c.delivery_date}: ${refund ? `₹${(refund / 100).toFixed(2)} refunded to your wallet. ` : ''}${note || 'Sorry for the trouble.'}`
      : `${LABELS[c.type]} on ${c.delivery_date}: ${note}`;
    await notify(client, c.customer_id, title, msg);
    return { ...summary(updated), transaction };
  });
}

module.exports = {
  TYPES, WINDOW_DAYS, MAX_PHOTO_BYTES, parsePhoto, refundToPaise,
  recentDeliveries, createComplaint, listForCustomer, listForAdmin, photo, resolveComplaint,
};
