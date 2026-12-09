# Dairy Delivery

A daily milk subscription app with three roles (Consumer, Rider, Admin) sharing one hosted backend.

| Part | Stack | Folder |
| --- | --- | --- |
| Backend API | Node.js + Express, PostgreSQL | `backend/` |
| Consumer + Rider + Admin app | Flutter (Android APK, one app, role picked by login) | `app/` |
| Admin panel on the web | The same Flutter app built for the web | `app/` (GitHub Pages) |

**Live:** API https://dairy-backend-n6uh.onrender.com · Admin web https://vaishnavi22sivakumar.github.io/dairy-delivery/ · APK https://github.com/Vaishnavi22Sivakumar/dairy-delivery/releases/download/latest-apk/worli-dairy.apk

## Test logins

OTP for every account is **123456** (fixed mock OTP).

| Role | Phone |
| --- | --- |
| Admin | 9000000001 |
| Rider A (Ravi) | 9000000011 |
| Rider B (Suresh) | 9000000012 |
| Consumer | 9100000001 … 9100000020 |

In the format the brief asks for:

| Role | Account state | Login (phone) | OTP |
| --- | --- | --- | --- |
| Consumer | Active subscription, wallet balance, a running streak, 7 days of history | 9100000001 | 123456 |
| Consumer | New account with no subscription | 9100000099 (any unused 10-digit number signs up a new consumer) | 123456 |
| Rider | Has a route assigned for today | 9000000011 | 123456 |
| Admin | Full access (APK or the web admin) | 9000000001 | 123456 |

Razorpay is in test mode: pay with Razorpay's published test cards or the test UPI ID `success@razorpay`.

Useful demo customers:
- **9100000016**: on a 6-day streak. The next delivery earns the 7-day badge and ₹20.
- **9100000020**: brand-new subscriber on the "Milk at ₹1 for 7 days" offer.
- **9100000004**: low wallet balance, so the low-balance warning shows.
- **9100000006**: was on vacation for 3 days last week (streak frozen, not broken).
- **9100000019**: pays cash on delivery. Rider B sees "collect ₹…" on this stop and enters the cash taken.
- **9100000002** and **9100000007**: each has an open complaint about yesterday's milk (one with a photo) in the admin Complaints queue.

## Running the backend locally

```bash
cd backend
cp .env.example .env          # set DATABASE_URL
npm install
npm run reset                 # create schema + seed demo data
npm run dev                   # http://localhost:4000/health
npm test                      # unit, integration and API error-case tests (needs a local dairy_test database)
```

Tests use a separate database, `postgres://postgres:postgres@localhost:5432/dairy_test` by default (override with `TEST_DATABASE_URL`). They drop and recreate its schema.

## Running the app locally

Needs the latest stable Flutter (Dart 3.14 or newer) and, for Android, Android Studio with an emulator or a phone with USB debugging on.

```bash
cd app
flutter pub get
# Against the live backend (default):
flutter run                                   # Android phone or emulator
flutter run -d chrome                         # web (admin panel and every role)
# Against the backend on your own computer:
flutter run --dart-define=API_URL=http://10.0.2.2:4000      # Android emulator
flutter run --dart-define=API_URL=http://192.168.1.20:4000  # real phone: your computer's Wi-Fi IP
flutter run -d chrome --dart-define=API_URL=http://localhost:4000
flutter test                                  # widget tests
```

## Shipping a change

Everything deploys from the `main` branch. Work on a branch, open a pull request, and merge when the checks are green.

| Part | What happens on merge to `main` | Where to watch |
| --- | --- | --- |
| Backend | Render pulls `main`, runs `npm ci`, then `npm run start:prod` (runs migrations, seeds only an empty database). Live in about 3 minutes. | Render dashboard → dairy-backend → Events / Logs |
| Android APK | GitHub Actions builds `worli-dairy.apk` and replaces it on the `latest-apk` release. The download link never changes. Every build is signed with the same demo key, so it installs over the previous version. | Actions → App build |
| Admin web | The same workflow builds the web app and publishes it to GitHub Pages. | Actions → App build → web |

Checks on every pull request: `Backend tests` (unit and API tests on a fresh Postgres) and `App build` (analyze, tests, APK). The APK from a pull request is attached to its run under Artifacts, so you can try it before merging.

To change an environment value (for example the Razorpay keys), edit it in Render → dairy-backend → Environment and save. Render restarts with it, no code change needed.

Database changes go in `backend/db/schema.sql` written so they can run again safely (`CREATE TABLE IF NOT EXISTS`, `ALTER TABLE ... ADD COLUMN IF NOT EXISTS`), because the start command applies the file on every deploy.

## Hosting (free tiers)

1. **Database: Neon.** Create a project at neon.tech, then copy the connection string (`postgresql://...?sslmode=require`).
2. **API: Render.** New → Blueprint → choose this repo. `render.yaml` sets everything up. Paste `DATABASE_URL` and the Razorpay test keys when asked. On first start the server creates the schema and seeds demo data if the database is empty.
3. **Razorpay test mode.** Dashboard → switch to Test Mode → API Keys → generate. Set these on Render only (never in the repo or the app; the app receives only the key id from the server):

   | Variable | Value |
   |---|---|
   | `RAZORPAY_KEY_ID` | `rzp_test_...` key id |
   | `RAZORPAY_KEY_SECRET` | the key secret |
   | `RAZORPAY_WEBHOOK_SECRET` | any long random string you choose, the same one you type in the webhook below |

   Then Dashboard (Test Mode) → Webhooks → Add: URL `https://<render-url>/payments/webhook`, the same secret, events `payment.captured`, `payment.failed`, `payment.authorized`, `order.paid`. The webhook is what credits the wallet when the app never comes back.

Render's free tier sleeps after 15 minutes idle, so the first request can take about 50 seconds.

## How the important rules work

**Everything runs on IST, on the server's clock.** `backend/src/lib/time.js` converts instants to IST dates (UTC+05:30, no DST). The phone's clock and time zone are never used to decide cutoff or lockout.

**Order cutoff (default 8:00 PM IST, configurable).** Orders for date D lock at the cutoff on D−1. Before that, the demand sheet is computed live from subscriptions, skips, pauses and add-ons, so a skip leaves the demand sheet immediately. After it, the day is *locked*: one `deliveries` row per customer is written with prices and offers frozen. The rider's route, the admin's demand sheet and the customer's calendar all read those rows, so there is one source of truth. Locking is lazy: the first request that needs a locked day locks it, guarded by a Postgres advisory lock. This means no cron job, which matters on a free host that sleeps.

**Changes after the cutoff.** Quantity changes, pauses and new subscriptions are moved to the day after tomorrow and the API returns a `notice` that the app shows as is. "Skip tomorrow" after the cutoff is refused with a clear message and the earliest date that can be skipped (see Q1).

**Rider lockout (default 7:00 AM IST, configurable).** Enforced in `services/riderSync.js`. At the lockout every still-pending stop becomes *Not delivered: missed delivery window*, and nobody is charged.

**Offline sync without duplicates.** Each rider tap gets a UUID (`client_action_id`) on the phone. `POST /rider/sync` replays the queue. The first time an id is seen, it is applied and its result stored in `rider_actions`. Every later replay returns the stored result and changes nothing. The wallet debit uses the key `delivery:<id>`, so even two different taps on the same stop charge once.

**Safe wallet.** `services/wallet.js` is the only code that changes a balance. It locks the customer row, and every ledger line has a unique `idempotency_key` (`delivery:42`, `razorpay:order_X`, `admin:1:<request id>`, `milestone:7:30`). Money is stored as whole paise.

**Razorpay: the server decides, never the app.** The server creates the order, the app opens Checkout, and whatever Checkout says (success, failure, back press) the app opens a payment status screen that asks the server. The server checks the callback signature `HMAC_SHA256(order_id|payment_id, key_secret)`, then asks Razorpay's API for the order's payments and credits only a payment Razorpay reports as `captured`, for exactly the order's amount in INR (an `authorized` one is captured by the server first). The webhook (signature over the raw body with the webhook secret) does the same on its own. Every path credits with the wallet key `razorpay:<order_id>` under a row lock, so one order credits once. Webhook deliveries are also de-duplicated by `x-razorpay-event-id`.

| Edge case | What happens |
|---|---|
| App killed during payment | The order id is saved on the phone before Checkout opens. Next launch opens the payment status screen first, which polls the server; the server asks Razorpay and settles it. If the phone has no record, `GET /payments/recharge/pending` returns any order whose result the user hasn't seen. |
| Back press out of Checkout | Status screen asks the server. No payment attempt at Razorpay: cancelled. A UPI request still open: stays pending until the bank answers. |
| Network lost when returning | The status screen keeps retrying with back-off and says it is offline. If the server can't reach Razorpay, the order stays pending (`gatewayUnreachable: true`). |
| Duplicate credit | Wallet idempotency key `razorpay:<order_id>` (unique index) + `SELECT ... FOR UPDATE` on the payment row. Tested with verify, polls and webhooks fired in parallel. |
| Late webhook after the app showed "failed" | The webhook still credits, and clears `acknowledged_at`, so the next launch shows "Payment successful" instead of the user never finding out. |
| Payment stays pending | Polls for ~2 minutes, then says the bank hasn't confirmed and lets the user close; the screen returns on each launch until there is a result. With no attempt in progress an order expires after 20 minutes; an attempt Razorpay still shows as open is given up after 24 hours. |
| Forged or replayed "success" from the app | A wrong signature is refused. A right signature with no captured payment at Razorpay credits nothing. A captured payment for a different amount is rejected. |

Endpoints: `POST /payments/recharge/order`, `POST /payments/recharge/verify`, `GET /payments/recharge/:orderId/status`, `GET /payments/recharge/pending`, `POST /payments/recharge/:orderId/ack`, `POST /payments/webhook`. Tests: `backend/test/payments.test.js` (Razorpay's API replaced by an in-memory fake).

**Offers (server-side only).**
- `intro_price`: new subscribers pay ₹1 per milk packet for their first 7 deliveries. The saving is shown on tomorrow's order before it is charged and on each wallet line.
- `recharge_bonus`: ₹100 extra on a ₹2,000+ recharge, once per customer. `GET /payments/recharge/preview` shows it before payment.

Usage limits are counted from `offer_redemptions` under the customer lock. A redemption is recorded only when a delivery is actually delivered, so a missed day doesn't use up an intro day.

**Streaks and milestones.** A streak counts consecutive delivered days. Milestones at 7, 30 and 90 days credit ₹20, ₹40 (free curd) and ₹150. The `(customer, milestone)` primary key means each is earned once.

**Vacation and streaks.** A vacation pause or a skip *freezes* the streak: it neither breaks it nor adds to it. Customers should not be punished for planning ahead, and a pause that resets their streak would push them to cancel instead of pausing. What breaks a streak is a failed payment (delivery skipped for low balance) or a not-delivered caused at the customer's end (not home, gate locked, address not found). A miss caused by us (*missed delivery window*) is neutral.

**Complaints (spoilt, leaking, missed).** The customer picks one of their deliveries from the last 3 days, says what went wrong and, for spoilt or leaking milk, adds a photo (required). The app shrinks the photo on the phone (1024 px, JPEG quality 70, usually under 200 KB) and sends it as base64; the server checks the real file bytes are JPEG or PNG, caps it at 400 KB and stores it in Postgres (`bytea`), so there is no extra storage service to run. One complaint per delivery (unique key). Admin sees an open-first queue with the photo, the rider and what that day cost, then resolves with an optional refund or rejects with a reason. The refund can't be more than the delivery charged (nothing for a day that wasn't charged) and goes through the same wallet code with the key `complaint:<id>`, so a double click, a retry or two admins at once credit it once. The customer is notified either way and sees the outcome under Account → Problems & refunds.

**Cash on delivery.** Admin switches a customer to *Cash* (Customers → tap a customer). A cash customer is never skipped for low balance. Each delivery still debits the wallet, which may go below zero: that is the money owed. The rider sees *Cash on delivery · collect ₹X* (today's milk plus anything owed) and types what was actually taken when tapping Delivered. The amount travels inside the same offline action, with the same UUID, so a replayed queue can't record it twice, and it is credited with the key `cash:<delivery id>`, so even a second tap on the stop records cash at most once. If the rider forgot the cash, the stop sheet lets them add it after Delivered. Admin → Cash collection shows each rider's total for the day, stop by stop, plus how much cash customers still owe.

**Low balance.** The warning shows when the balance covers fewer than 2 days (configurable) of the average daily cost. At lock time, if the wallet can't cover tomorrow's order, that day is skipped with reason `low_balance` and the customer is notified, so the business never delivers on credit (cash-on-delivery customers are the one exception, see above).

## API overview

All routes except `/auth/*`, `/health` and `/payments/webhook` need `Authorization: Bearer <token>`.

| Area | Routes |
| --- | --- |
| Auth | `POST /auth/otp/request`, `POST /auth/otp/verify` |
| Consumer | `GET /me/home`, `GET/PUT /me/profile`, `GET /me/products`, `GET/POST /me/subscriptions`, `PATCH/DELETE /me/subscriptions/:id`, `POST /me/skip`, `GET/POST /me/pauses`, `DELETE /me/pauses/:id`, `GET/POST /me/addons`, `DELETE /me/addons/:id`, `GET /me/wallet`, `GET /me/statement?month=YYYY-MM`, `GET /me/calendar?month=YYYY-MM`, `GET /me/offers`, `GET /me/notifications`, `POST /me/device-token`, `GET /me/complaints/deliveries`, `GET/POST /me/complaints`, `GET /me/complaints/:id/photo` |
| Payments | `GET /payments/status`, `GET /payments/recharge/preview?amount=`, `POST /payments/recharge/order`, `POST /payments/recharge/verify`, `POST /payments/webhook` |
| Rider | `GET /rider/route`, `POST /rider/stops/:id/mark`, `POST /rider/sync`, `PUT /rider/route/order` |
| Admin | `GET/POST /admin/products`, `PATCH /admin/products/:id`, `GET /admin/customers`, `GET/POST /admin/customers/:id/wallet`, `GET /admin/demand[?format=csv]`, `GET/POST /admin/riders`, `PUT /admin/riders/:id/route`, `GET /admin/status`, `GET/PUT /admin/settings`, `GET/POST /admin/offers`, `PATCH /admin/offers/:id`, `GET /admin/reports/daily`, `PUT /admin/customers/:id/payment-mode`, `GET /admin/complaints?status=open\|resolved\|rejected\|all`, `GET /admin/complaints/:id/photo`, `POST /admin/complaints/:id/resolve`, `GET /admin/cash?date=` |

Amounts in the API are paise (₹60 = 6000). Exception: admin product prices, manual wallet adjustments and complaint refunds take rupees, because people type them. The rider's `cash_collected` is paise like the rest of the sync payload.

## Scope cuts

- Referral codes, Silver/Gold levels and scratch cards are not built (see next steps below).
- Complaint photos live in Postgres to avoid running file storage. Fine for a few thousand complaints; move them to object storage (S3 or Cloudflare R2) once the table grows past a few GB.
- Proof-of-delivery photos are uploaded by the app to Firebase Storage; the backend stores the URL. GPS + timestamp is accepted as proof on its own.
- Push notifications are sent through FCM only if `FIREBASE_SERVICE_ACCOUNT` is set. Otherwise they are stored in-app (`/me/notifications`).

## Business questions

*Draft answers, to be finalised.*

**1. "Skip tomorrow" at 8:05 PM.**
Refuse it, clearly: "Tomorrow's order locked at 8:00 PM and is already being packed. You can skip from the day after." Offer a one-tap "Skip day after tomorrow" button instead. We don't silently skip the day after, because the customer asked for tomorrow and would be surprised to get milk then and nothing the next day. We don't honour it either: at 8:00 PM the demand sheet goes to procurement, so a late skip means milk packed for nobody. A firm, well-explained cutoff is fairer than exceptions. If late skips are common, the fix is a reminder notification at 7:30 PM, not a softer cutoff.

**2. A stop marked Not delivered.**
Wallet: no charge. The debit only happens on Delivered, so there is nothing to refund. Any intro-offer day isn't used up either. Unsold milk: it goes back to the hub on the rider's return and is logged as a return against the route, then sold as same-day stock or written off. Over time this feeds the not-delivered rate per route and per customer. Notifications: the customer is told right away with the reason and that they weren't charged. Repeated "customer unavailable" days should prompt them to check delivery instructions or pause.

**3. Delivered offline at 6:55, synced at 7:20.**
The phone records how long ago the tap happened using its monotonic clock (time since boot), which changing the phone's clock doesn't affect, and sends that as `age_ms`. The server computes tap time = server receive time − `age_ms`. 7:20 − 25 min = 6:55, before the 7:00 lockout, so it's accepted, charged once, and converts the auto "missed window" status to Delivered. The phone's wall-clock time is stored only to flag skew. Actions older than 24 hours or dated before the route existed are rejected. The GPS fix time and location in the proof give a second check.

**4. Estimating tomorrow's demand.**
Start from locked subscriptions and add-ons, then adjust for: new sign-ups whose start date is tomorrow (known), plus a trailing average of same-day sign-ups. Vacations: known pauses are already removed, and unannounced absences can be estimated from each route's recent not-delivered rate. Festivals and weekends: use last year's festival lift per product (curd and paneer spike around Diwali and Pongal, milk dips on long weekends) and weekday patterns from history. Weather: hot days push curd and buttermilk. Keep a small buffer per product sized to the forecast error, and track forecast vs actual daily.

**5. Which feature does most to reduce wastage?**
The hard 8 PM cutoff with a locked demand sheet. Procurement packs exactly what is locked, so nothing is packed "just in case". Skips, vacations and add-ons all flow into the same sheet before cutoff, and the low-balance check at lock time drops orders that wouldn't be paid for before they are packed, not after. The not-delivered reason codes then show which routes and customers cause returns, so admin can act on them.

**6. One metric for the top of the admin home screen.**
Today's delivered-on-time rate per route (delivered ÷ locked stops, live until 7 AM). It is the business's promise in one number: milk at the door before 7. It moves while riders work, so admin can call a slow rider at 6:30 and not find out at 7:01. Revenue and wastage both follow from it, because every missed stop is unbilled milk that comes back.

**7. Which mechanic keeps customers, and how to stop abuse?**
The delivery streak with milestone rewards. It rewards exactly the behaviour we want (staying subscribed with a funded wallet), and because vacations freeze it, customers pause instead of cancelling. Abuse controls: the ₹1 intro offer applies only to accounts with no previous delivery, is counted per delivered day (not per signup), and is capped at 7. Every reward is computed on the server and written with a unique key, so it can't be claimed twice. Next I would add one intro offer per delivery address and per device, because fake accounts still need a real address to receive milk.

**8. What I cut, and the next week.**
Built after the first cut: complaints with photos and refund-to-wallet, and cash on delivery with per-stop cash collection. Still cut: referral codes, Silver/Gold levels, scratch cards and a rider leaderboard. I kept the core flows solid instead: cutoff, lockout, offline sync and wallet safety.

Next steps, simplest first, each reusing the wallet's idempotency keys:
1. **Referrals.** A `referral_code` per customer and `referred_by` at signup. Credit both wallets with the key `referral:<new customer id>` only after the friend's first *paid* delivery, so fake signups earn nothing; one referral reward per delivery address.
2. **Levels (Silver/Gold).** No new table: compute from delivered days in the last 90 days (for example 60+ = Silver, 80+ = Gold) and show the badge; perks are an `offers` row with eligibility `level`.
3. **Scratch cards.** Award a card at a milestone (`scratch:<customer>:<milestone>`), pick the prize on the server when it is created (never on the phone), and credit it with that key when scratched.

Also next: per-address offer limits, a 7:30 PM "order locks soon" reminder, and a demand forecast using weekday and festival history.

## Where AI was used

Claude (Anthropic) helped scaffold the backend: schema, services, routes and tests. Every design choice above was reviewed and is explained in code comments so it can be changed live.
