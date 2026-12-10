# ANR Travels — quickest free-host launch plan

## Target setup

| Part | Choice | Purpose |
|---|---|---|
| Staff web app | Cloudflare Workers Static Assets | Serve the built Flutter web app over HTTPS |
| App server | Render Free Node.js web service | Run the existing 26 callable actions and Firebase Admin SDK |
| Sign-in and database | Firebase Authentication + Firestore on the existing project | Keep staff accounts, rules, indexes and booking data |
| SMS gateway | Notify.lk | Send booking, payment, cancellation and refund messages |

Use the existing Node.js HTTP adapter in `functions/src/server.ts`. Do not
rewrite the backend as a Cloudflare Worker: the current server and Firebase
Admin integration are designed for Node.js, and a Worker migration would add
work without helping us finish faster.

The existing production-trial decisions remain in force: use project
`anrbus-bd70a`, cap SMS at 10 per Sri Lankan day, and do not put receipt links
in SMS. No Firebase Cloud Functions or paid Google hosting are needed for
this target. Firebase Auth and Firestore still have their own free-tier
quotas; Notify.lk credits and any over-limit hosting usage are not guaranteed
to be free.

## Finish in this order

### 1. Freeze the release settings

- Keep the local demo and production environments separate.
- Production Flutter builds must select the production Firebase options and
  `APP_ENV=production`; set `SERVER_URL` to the Render HTTPS origin.
- Set Render `APP_ENV=production`, the exact Cloudflare Worker origin in
  `ALLOWED_ORIGINS`, and a randomly generated `SWEEP_TOKEN`.
- Store Firebase service-account credentials and Notify.lk credentials only
  in Render's secret/environment settings. Never put them in the Flutter
  build, source files, or this plan.
- Configure Firebase Authentication's authorized domains for the Worker
  hostname and verify the password-setup flow on that hostname.
- Keep `CUSTOMER_LINK_BASE_URL` unset for this trial, matching the decision
  not to send receipt links.

### 2. Deploy the server and verify it

- Create a Render Free web service with root `functions`, build
  `npm ci && npm run build`, and start `npm start`.
- Confirm `GET /health` returns `200 ok`.
- Check the Firebase Admin identity can verify Firebase ID tokens and read
  and write the production Firestore project.
- Check CORS permits only the production Worker origin; confirm an absent or
  invalid ID token cannot perform a protected action.
- Keep the existing callable authorization, permission checks, transactions,
  idempotency and daily SMS limit enabled.
- Configure a Cloudflare Worker Cron Trigger to call `POST /sweep` every
  15 minutes with `X-Sweep-Token`. This recovers queued/retryable SMS
  messages; it must never contain the token in source or logs.

### 3. Publish and exercise the web app

- Use `.github/workflows/deploy-cloudflare.yml` to build Flutter with a
  cached, pinned SDK and deploy with Wrangler. Set GitHub repository
  variables `APP_WEB_URL` (the Worker HTTPS URL) and `SERVER_URL` (the
  Render HTTPS origin), and repository secrets `CLOUDFLARE_API_TOKEN` and
  `CLOUDFLARE_ACCOUNT_ID`.
- Disconnect the failing Cloudflare Workers Builds Git integration so it
  does not run a second build without Flutter installed. The GitHub Actions
  workflow runs from the repository root and builds the app into
  `build/web_production`; Wrangler deploys that directory from
  `wrangler.jsonc`.
- Test sign-in, password setup, trip viewing, booking, payment, partial-seat
  cancellation, refund, reports and staff permissions from a phone-sized
  browser.
- Confirm no emulator URL or demo project is present in the release build.
- Confirm bookings and receipts still work after refreshing the page.

### 4. Enable Notify.lk cautiously

- Create a fresh Notify.lk API key and store it as a Render secret.
- Confirm the approved sender ID and account balance with the owner.
- Start with `SMS_MODE=test` and an owner-approved test recipient; verify one
  message end-to-end.
- Switch to `SMS_MODE=production` only after that succeeds. Keep the hard
  server-side limit at 10 messages per Sri Lankan day and verify the
  eleventh message is not sent.
- Verify staff can see sent/failed/unknown results and the owner can see
  daily use. A provider "accepted" result is not proof of phone delivery.

### 5. Go-live gate

Do not announce the app as live until all of these pass:

- The production web URL works from the owner's iPhone and staff phones.
- An owner and a restricted coworker can sign in; disabled access is
  rejected on the next protected action.
- A complete test booking, payment, cancellation and refund completes
  against the intended Firebase project.
- Notify.lk sends only the approved test message, then respects the
  production daily limit.
- Firestore rules and required indexes are deployed and verified.
- A data backup exists and a restore method is written down before real
  customer operations begin.

## Practical limits and trade-offs

- Render Free services can sleep after inactivity, so the first request may
  be slow. The scheduled SMS sweep can also wake the server.
- Render's free instance hours are shared by the workspace and limited each
  month. Do not add a keep-alive ping; accept cold starts rather than
  consuming the free allowance continuously.
- Free hosting and free Firebase quotas can change. Check the provider
  dashboards before launch and stop if a payment method or paid upgrade is
  required.
- Customer receipt links are intentionally excluded from this first launch.
  Re-enable them only after a public receipt-page route and its privacy
  checks are confirmed on the chosen host.

## Owner actions needed to execute

1. Add the Cloudflare token and account ID as GitHub repository secrets,
   set the two public GitHub repository variables, and provide access to the
   Render account or deploy while the owner operates those dashboards.
2. Provide the production Firebase service-account credential securely and
   set the new Notify.lk key as a Render secret; do not paste either into
   chat or commit them.
3. Confirm the production Worker URL, approved Notify.lk sender ID, test
   phone, and that the Firebase project is allowed to remain on its current
   billing plan.
4. Approve the production smoke test and the first real SMS.

## Provider references

- [Cloudflare Workers Static Assets](https://developers.cloudflare.com/workers/static-assets/)
- [Cloudflare Workers pricing and free limits](https://developers.cloudflare.com/workers/platform/pricing/)
- [Render free services](https://render.com/docs/free)
