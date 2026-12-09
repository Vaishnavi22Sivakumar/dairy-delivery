-- Dairy delivery schema.
-- Conventions:
--   * Money is stored as integer paise (₹60.00 = 6000) to avoid float rounding.
--   * Business dates (delivery_date etc.) are IST calendar dates stored as DATE.
--   * Instants (created_at etc.) are TIMESTAMPTZ (UTC under the hood).

CREATE TABLE IF NOT EXISTS settings (
  key   TEXT PRIMARY KEY,
  value TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS users (
  id         SERIAL PRIMARY KEY,
  phone      TEXT NOT NULL UNIQUE,
  name       TEXT NOT NULL DEFAULT '',
  role       TEXT NOT NULL CHECK (role IN ('consumer', 'rider', 'admin')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Extra fields for users with role = consumer.
CREATE TABLE IF NOT EXISTS customers (
  user_id               INT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  address               TEXT NOT NULL DEFAULT '',
  lat                   DOUBLE PRECISION,
  lng                   DOUBLE PRECISION,
  delivery_instructions TEXT NOT NULL DEFAULT '',
  rider_id              INT REFERENCES users(id),     -- whose route this customer is on
  route_order           INT NOT NULL DEFAULT 0,       -- position on that route
  wallet_balance        BIGINT NOT NULL DEFAULT 0     -- paise; always equals SUM(wallet_transactions.amount)
);

CREATE TABLE IF NOT EXISTS products (
  id         SERIAL PRIMARY KEY,
  name       TEXT NOT NULL,
  unit       TEXT NOT NULL,                 -- e.g. '500 ml', '200 g'
  price      INT  NOT NULL CHECK (price >= 0), -- paise per unit
  category   TEXT NOT NULL DEFAULT 'milk',  -- milk | curd | paneer | ghee | butter ...
  is_active  BOOLEAN NOT NULL DEFAULT true,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- A quantity change is modelled as: end the old row the day before, start a
-- new row on the effective date. History stays intact and easy to reason about.
CREATE TABLE IF NOT EXISTS subscriptions (
  id          SERIAL PRIMARY KEY,
  customer_id INT NOT NULL REFERENCES customers(user_id),
  product_id  INT NOT NULL REFERENCES products(id),
  quantity    INT NOT NULL CHECK (quantity > 0),
  frequency   TEXT NOT NULL CHECK (frequency IN ('daily', 'alternate', 'weekdays')),
  weekdays    INT[] NOT NULL DEFAULT '{}',  -- 0 = Sunday ... 6 = Saturday, used when frequency = weekdays
  start_date  DATE NOT NULL,
  end_date    DATE,                          -- inclusive; NULL = open ended
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS subscriptions_customer_idx ON subscriptions(customer_id);

-- "Skip tomorrow" (one date) and vacation pauses (a range) both live here.
CREATE TABLE IF NOT EXISTS pauses (
  id          SERIAL PRIMARY KEY,
  customer_id INT NOT NULL REFERENCES customers(user_id),
  subscription_id INT REFERENCES subscriptions(id), -- NULL = pause every subscription
  from_date   DATE NOT NULL,
  to_date     DATE NOT NULL,
  kind        TEXT NOT NULL CHECK (kind IN ('skip', 'vacation')),
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (to_date >= from_date)
);
CREATE INDEX IF NOT EXISTS pauses_customer_idx ON pauses(customer_id, from_date, to_date);

-- One-time extras for a single date.
CREATE TABLE IF NOT EXISTS addons (
  id            SERIAL PRIMARY KEY,
  customer_id   INT NOT NULL REFERENCES customers(user_id),
  product_id    INT NOT NULL REFERENCES products(id),
  quantity      INT NOT NULL CHECK (quantity > 0),
  delivery_date DATE NOT NULL,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS offers (
  id          SERIAL PRIMARY KEY,
  name        TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  -- intro_price:    first N deliveries of a category at a fixed unit price (value = price in paise)
  -- recharge_bonus: recharge >= min_amount earns a bonus credit (value = bonus paise, or percent if is_percent)
  type        TEXT NOT NULL CHECK (type IN ('intro_price', 'recharge_bonus')),
  value       INT NOT NULL,
  is_percent  BOOLEAN NOT NULL DEFAULT false,
  min_amount  INT NOT NULL DEFAULT 0,       -- recharge_bonus: minimum recharge, paise
  category    TEXT,                         -- intro_price: which product category it applies to
  eligibility TEXT NOT NULL DEFAULT 'all' CHECK (eligibility IN ('all', 'new_customers')),
  usage_limit INT NOT NULL DEFAULT 1,       -- max redemptions per customer
  starts_at   DATE NOT NULL,
  ends_at     DATE,                         -- inclusive; NULL = no end
  is_active   BOOLEAN NOT NULL DEFAULT true,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Which dates have been "locked" (orders turned into delivery rows).
-- Locking happens lazily the first time anyone needs a date after its cutoff.
CREATE TABLE IF NOT EXISTS locked_days (
  delivery_date DATE PRIMARY KEY,
  locked_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
  swept_at      TIMESTAMPTZ   -- set once open stops were closed at the rider lockout
);

-- One row per customer per date once that date is locked.
CREATE TABLE IF NOT EXISTS deliveries (
  id             SERIAL PRIMARY KEY,
  delivery_date  DATE NOT NULL,
  customer_id    INT NOT NULL REFERENCES customers(user_id),
  rider_id       INT REFERENCES users(id),
  route_order    INT NOT NULL DEFAULT 0,
  status         TEXT NOT NULL CHECK (status IN ('pending', 'delivered', 'not_delivered', 'skipped')),
  reason         TEXT,           -- not_delivered / skipped reason
  amount         BIGINT NOT NULL DEFAULT 0,   -- paise owed if delivered (after offers)
  discount       BIGINT NOT NULL DEFAULT 0,   -- paise saved by offers
  proof_photo_url TEXT,
  proof_lat      DOUBLE PRECISION,
  proof_lng      DOUBLE PRECISION,
  event_at       TIMESTAMPTZ,   -- when the rider did it (server's estimate, see sync.js)
  synced_at      TIMESTAMPTZ,   -- when the server received it
  bottles_collected INT NOT NULL DEFAULT 0,
  offer_id       INT REFERENCES offers(id),   -- intro offer priced into this delivery, if any
  UNIQUE (delivery_date, customer_id)
);
CREATE INDEX IF NOT EXISTS deliveries_rider_idx ON deliveries(rider_id, delivery_date);

CREATE TABLE IF NOT EXISTS delivery_items (
  id          SERIAL PRIMARY KEY,
  delivery_id INT NOT NULL REFERENCES deliveries(id) ON DELETE CASCADE,
  product_id  INT NOT NULL REFERENCES products(id),
  quantity    INT NOT NULL,
  unit_price  INT NOT NULL,       -- price at lock time, paise
  source      TEXT NOT NULL CHECK (source IN ('subscription', 'addon'))
);

-- Append-only wallet ledger. idempotency_key makes every credit/debit
-- happen at most once: e.g. 'delivery:123', 'razorpay:order_abc'.
CREATE TABLE IF NOT EXISTS wallet_transactions (
  id              SERIAL PRIMARY KEY,
  customer_id     INT NOT NULL REFERENCES customers(user_id),
  amount          BIGINT NOT NULL,   -- paise; + credit, - debit
  type            TEXT NOT NULL,     -- recharge | delivery | offer_bonus | reward | admin_credit | admin_debit | refund
  description     TEXT NOT NULL,
  idempotency_key TEXT NOT NULL UNIQUE,
  balance_after   BIGINT NOT NULL,
  meta            JSONB NOT NULL DEFAULT '{}',
  created_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS wallet_tx_customer_idx ON wallet_transactions(customer_id, created_at DESC);

-- Razorpay orders we created. We credit only after verifying the signature.
CREATE TABLE IF NOT EXISTS payments (
  id                SERIAL PRIMARY KEY,
  customer_id       INT NOT NULL REFERENCES customers(user_id),
  razorpay_order_id TEXT NOT NULL UNIQUE,
  razorpay_payment_id TEXT,
  amount            BIGINT NOT NULL,       -- paise
  bonus             BIGINT NOT NULL DEFAULT 0, -- offer bonus promised at order time
  offer_id          INT,
  status            TEXT NOT NULL DEFAULT 'created' CHECK (status IN ('created', 'paid', 'failed')),
  created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
  paid_at           TIMESTAMPTZ
);

-- One row per use. UNIQUE(offer, customer, ref) stops double redemption of
-- the same event; the usage limit is checked under a row lock on the customer.
CREATE TABLE IF NOT EXISTS offer_redemptions (
  id          SERIAL PRIMARY KEY,
  offer_id    INT NOT NULL REFERENCES offers(id),
  customer_id INT NOT NULL REFERENCES customers(user_id),
  ref         TEXT NOT NULL,      -- 'delivery:123' or 'razorpay:order_abc'
  discount    BIGINT NOT NULL,    -- paise
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (offer_id, customer_id, ref)
);

-- A customer earns each milestone at most once (primary key enforces it).
CREATE TABLE IF NOT EXISTS milestone_rewards (
  customer_id INT NOT NULL REFERENCES customers(user_id),
  milestone   INT NOT NULL,       -- streak length in days: 7, 30, 90
  reward      BIGINT NOT NULL,    -- paise credited
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (customer_id, milestone)
);

-- Every offline/online rider action, keyed by an id the phone generates.
-- Replaying the same action returns the stored result instead of re-applying it.
CREATE TABLE IF NOT EXISTS rider_actions (
  client_action_id TEXT PRIMARY KEY,
  rider_id         INT NOT NULL REFERENCES users(id),
  delivery_id      INT,   -- no FK: we also store rejected actions for unknown stops
  payload          JSONB NOT NULL,
  result           JSONB NOT NULL,
  received_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS notifications (
  id          SERIAL PRIMARY KEY,
  user_id     INT NOT NULL REFERENCES users(id),
  title       TEXT NOT NULL,
  body        TEXT NOT NULL,
  is_read     BOOLEAN NOT NULL DEFAULT false,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS device_tokens (
  user_id   INT NOT NULL REFERENCES users(id),
  token     TEXT NOT NULL,
  PRIMARY KEY (user_id, token)
);

-- ---------- Added after launch (safe to re-run on an existing database) ----------

-- Cash on delivery. 'cod' customers are not skipped for low balance: each delivery
-- is still debited from the wallet (it can go below zero = money owed) and the
-- cash the rider collects is credited back, so the wallet shows what is due.
ALTER TABLE customers ADD COLUMN IF NOT EXISTS payment_mode TEXT NOT NULL DEFAULT 'wallet';
DO $$ BEGIN
  ALTER TABLE customers ADD CONSTRAINT customers_payment_mode_chk CHECK (payment_mode IN ('wallet', 'cod'));
EXCEPTION WHEN duplicate_object THEN NULL; END $$;

-- Cash the rider took at this stop (paise). Credited once via wallet key 'cash:<delivery id>'.
ALTER TABLE deliveries ADD COLUMN IF NOT EXISTS cash_collected BIGINT NOT NULL DEFAULT 0;

-- Customer complaints about one delivery. The photo is a small compressed JPEG/PNG
-- kept in Postgres (bytea) so there is no file storage to run. One complaint per delivery.
CREATE TABLE IF NOT EXISTS complaints (
  id              SERIAL PRIMARY KEY,
  customer_id     INT NOT NULL REFERENCES customers(user_id),
  delivery_id     INT NOT NULL REFERENCES deliveries(id),
  type            TEXT NOT NULL CHECK (type IN ('spoilt', 'leaked', 'missed', 'other')),
  description     TEXT NOT NULL DEFAULT '',
  photo           BYTEA,
  photo_mime      TEXT,
  status          TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'resolved', 'rejected')),
  refund_amount   BIGINT NOT NULL DEFAULT 0,   -- paise credited to the wallet on resolve
  resolution_note TEXT,
  resolved_by     INT REFERENCES users(id),
  created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
  resolved_at     TIMESTAMPTZ,
  UNIQUE (customer_id, delivery_id)
);
CREATE INDEX IF NOT EXISTS complaints_status_idx ON complaints(status, created_at DESC);

INSERT INTO settings (key, value) VALUES
  ('order_cutoff', '20:00'),
  ('rider_lockout', '07:00'),
  ('low_balance_days', '2')
ON CONFLICT (key) DO NOTHING;

-- Razorpay payments: full status lifecycle so the app can resume a payment
-- after it was killed. 'created' = waiting on the gateway (pending).
-- Every status is decided by the server after asking Razorpay, never by the app.
ALTER TABLE payments DROP CONSTRAINT IF EXISTS payments_status_check;
ALTER TABLE payments ADD CONSTRAINT payments_status_check
  CHECK (status IN ('created', 'paid', 'failed', 'cancelled', 'expired'));
ALTER TABLE payments ADD COLUMN IF NOT EXISTS failure_reason  TEXT;
ALTER TABLE payments ADD COLUMN IF NOT EXISTS method          TEXT;
ALTER TABLE payments ADD COLUMN IF NOT EXISTS updated_at      TIMESTAMPTZ NOT NULL DEFAULT now();
ALTER TABLE payments ADD COLUMN IF NOT EXISTS last_checked_at TIMESTAMPTZ;
-- Set when the app has shown the final result to the user. Until then the app
-- opens the payment status screen on launch.
ALTER TABLE payments ADD COLUMN IF NOT EXISTS acknowledged_at TIMESTAMPTZ;
CREATE INDEX IF NOT EXISTS payments_customer_open_idx ON payments (customer_id, created_at DESC) WHERE acknowledged_at IS NULL;

-- Razorpay webhook deliveries already processed (by x-razorpay-event-id), so a
-- retried delivery is answered without doing the work twice.
CREATE TABLE IF NOT EXISTS razorpay_events (
  event_id    TEXT PRIMARY KEY,
  event       TEXT NOT NULL,
  order_id    TEXT,
  received_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
