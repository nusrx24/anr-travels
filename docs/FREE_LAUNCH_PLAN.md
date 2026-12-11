# ANR Travels — Cloudflare Worker launch plan

## Target setup

| Part | Choice | Purpose |
|---|---|---|
| Staff web app and API | Existing Cloudflare Worker Free | Serve Flutter assets and callable API routes |
| Sign-in and database | Existing Firebase Authentication and Firestore project | Keep staff accounts, rules, indexes, and booking data |
| SMS gateway | Notify.lk | Send booking, payment, cancellation, and refund messages |

The Worker serves static assets from `build/web_production` and routes API
requests to the existing business handlers in `functions/src`. Firestore
access uses its REST API with service-account credentials held as a Worker
Secret. Firebase callable authorization, permission checks, transactions,
and daily SMS limits must remain enabled.

The production Firebase project is `anrbus-bd70a`. Firebase Auth and
Firestore remain subject to their own quotas; Notify.lk credits and any
over-limit usage are not guaranteed to be free. Do not configure a paid
hosting service or add a payment method for this launch.

## Finish in this order

### 1. Configure Cloudflare

- Keep the Worker name `anr-travels` and URL
  `https://anr-travels.anrtravelsevr26.workers.dev`.
- Add GitHub Actions repository secrets `CLOUDFLARE_ACCOUNT_ID` and
  `CLOUDFLARE_API_TOKEN`.
- Add the Firebase service-account JSON as a Worker Secret, not as a file or
  a GitHub build variable.
- Add the message-provider secrets only when preparing the controlled SMS
  test.
- Keep production data and the local demo environment separate.

### 2. Build and deploy

- GitHub Actions builds Flutter web in release mode with production
  `APP_ENV`.
- Both `APP_WEB_URL` and `SERVER_URL` are set to the Worker URL.
- Wrangler deploys the Worker and `build/web_production` static assets.
- Confirm the Worker health endpoint returns `200 ok`.
- Confirm `/flutter_bootstrap.js` and `/main.dart.js` return `200`.
- Confirm invalid or absent Firebase ID tokens cannot perform protected
  actions.
- Confirm CORS permits only the Worker origin.

### 3. Exercise the application

- Test sign-in and password setup from a phone-sized browser.
- Test trip viewing, booking, payment, partial-seat cancellation, refund,
  reports, and staff permissions against the intended Firebase project.
- Refresh the page and verify bookings and receipts remain available.
- Confirm no emulator URL or demo project is present in the release build.
- Verify public customer-link routes preserve their privacy controls.

### 4. Enable Notify.lk cautiously

- Store Notify.lk credentials and approved test recipients only as Worker
  Secrets.
- Confirm the approved sender ID and account balance with the owner.
- Start in test mode and send one message only to the owner's approved test
  number.
- Enable production sending only after the test succeeds.
- Keep the hard server-side production limit at 10 messages per Sri Lankan
  day and verify the next message is not sent.
- Verify staff can see sent/failed/unknown results. Provider acceptance does
  not prove delivery to a phone.

## Go-live gate

Do not announce the app as live until:

- The production Worker URL works on the owner's iPhone and staff phones.
- An owner and a restricted coworker can sign in; disabled access is
  rejected on the next protected action.
- A complete test booking, payment, cancellation, and refund work against
  the intended Firebase project.
- Notify.lk sends only the approved test message and respects the
  production daily limit.
- Firestore rules and required indexes are deployed and verified.
- A data backup exists and a restore method is documented.

## Owner actions

1. Add Cloudflare deployment credentials to GitHub Actions settings.
2. Add the Firebase service-account JSON to Worker Secrets without sharing
   the value in chat or committing it.
3. Confirm the approved Notify.lk sender ID, test phone, and that existing
   Firebase quotas are sufficient.
4. Approve the controlled production smoke test and first real SMS.

## Provider references

- [Cloudflare Workers pricing and free limits](https://developers.cloudflare.com/workers/platform/pricing/)
- [Cloudflare Workers static assets](https://developers.cloudflare.com/workers/static-assets/)
- [Firebase Firestore quotas](https://firebase.google.com/docs/firestore/quotas)
