# Staging runbook: real SMS → TinyURL → customer receipt

Goal of the first staging test (owner's priority, 2026-12-09):

> Record a payment → the payment SMS is prepared automatically → a real
> TinyURL is created → ONE approved test SMS is sent → the owner opens the
> TinyURL on their phone over mobile data → the branded payment receipt
> appears (logo, booking numbers, amount received, balance).

Every command below changes a real Google Cloud / Firebase project. Run
nothing here without the owner's explicit approval. Always name the
project with `--project`: the repository default (`.firebaserc`) is the
REAL production project `anrbus-bd70a`, which this test never touches.

## What the code allows (prepared locally, 2026-12-09)

- **Staging is enabled only in the one project named by
  `STAGING_PROJECT_ID`** (`functions/.env.<project>`), with
  `APP_ENV=staging`, deployed (never on an emulator). The production
  project and `demo-*` projects can never qualify
  (functions/src/environment.ts `stagingAllowed`). Production stays
  refused; `SMS_MODE=production` stays refused.
- Staging records are new (`testOnly: false`); local emulator data is
  never copied or changed.
- Unchanged: sign-in, permissions, customer-link verification (last 4
  phone digits for short links, 5 tries), expiry, revocation, rate
  limits, the unknown-outcome rules and owner approval in test mode.
- Test mode: every message is held until the owner approves it. New:
  **"Don't send…"** (owner, test mode) leaves a held message unsent, so
  the booking's held confirmation does not block its payment SMS.
- The staff app: a build with `--dart-define=APP_ENV=staging` uses only
  `lib/firebase_options_staging.dart` (refuses to start while it is
  empty; never falls back to production) and shows "STAGING test".

## Staging settings

`functions/.env.<staging-id>` (Git-ignored; deployed with the functions;
no secrets in it):

```
APP_ENV=staging
STAGING_PROJECT_ID=<staging-id>
SMS_MODE=test
SMS_TEST_DAILY_LIMIT=1
CUSTOMER_LINK_BASE_URL=https://<staging-id>.web.app/t
SHORT_LINKS=tinyurl
```

Secrets (Secret Manager; values never shown):
`NOTIFYLK_USER_ID`, `NOTIFYLK_API_KEY`, `SMS_TEST_RECIPIENTS` (only the
owner's approved phone), `TINYURL_API_TOKEN`, copied from
`functions\.secret.local` by:

```powershell
.\scripts\staging-copy-secrets.ps1 -Project <staging-id> -ConfirmProject <staging-id>
```

## Steps (after approval)

| # | Who | Step |
|---|---|---|
| 1 | Claude | `firebase.cmd projects:create <staging-id>`; alias `staging` in `.firebaserc` (default stays unchanged) |
| 2 | Owner | Firebase console → the staging project → upgrade to **Blaze**; Billing → Budgets → alert (e.g. USD 5) |
| 3 | Owner | Console → Authentication → Get started → **Email/Password** → Enable |
| 4 | Claude | `firebase.cmd firestore:databases:create "(default)" --location <region> --project <staging-id>` |
| 5 | Claude | `firebase.cmd apps:create WEB "ANR staging" --project <staging-id>`; fill `lib/firebase_options_staging.dart` from `apps:sdkconfig` (public identifiers) |
| 6 | Claude | Write `functions/.env.<staging-id>`; run `staging-copy-secrets.ps1` |
| 7 | Claude | `npm test` in functions; deploy `firestore:rules,firestore:indexes`, then `functions`, then `flutter build web --release --dart-define=APP_ENV=staging` and `deploy --only hosting` — all with `--project <staging-id>` |
| 8 | Claude | Check `https://<staging-id>.web.app/` and `/t/` headers (no-store, noindex, CSP, no-referrer, HSTS) |
| 9 | Owner | `gcloud auth application-default login`, then `cd functions; node scripts/bootstrap_owner.cjs --project <staging-id> --email <you> --name "<name>" --confirm-project <staging-id>`; open the printed setup link (private) and set a password |
| 10 | Owner/Claude | `node scripts/staging_seed.cjs --project <staging-id> --confirm-project <staging-id>`: company details + logo, test bus, route, trip draft (fresh records) |

## The controlled test (owner, on staging)

1. Sign in at `https://<staging-id>.web.app` (shows "STAGING test").
2. Trips → the staging trip → review → **Open**.
3. Book 1 seat for yourself with the **approved phone number**.
4. More → Text Messages → the held **Booking confirmation** →
   **Don't send…** (no credit used).
5. Record a **cash payment of Rs. 500** (of Rs. 1,000).
6. **Before spending an SMS:** booking → **Create a link to share…** →
   open that full link on your phone **over mobile data** (Wi-Fi off):
   logo, "Bookings: 077 93 93 967 / 076 01 62 610", CITY OF ERAVUR,
   Rs. 500 received, Rs. 500 balance, receipt. (This link needs no
   digits.)
7. **Real TinyURL, still no SMS:** Text Messages → **Payment received** →
   **Prepare receipt link (no SMS)…**. The app shows a real
   `https://tinyurl.com/…` link and the exact SMS text. Open the TinyURL on
   your phone over mobile data: it must ask for the **last 4 digits** of
   the booking's mobile number, then show **"Your payment"** Rs. 500.00,
   receipt P1, balance Rs. 500.00, logo and booking numbers. (A wrong
   code 5 times locks that link for good.)
8. **Only then:** **Send this test message…** → the dialog shows the exact
   outgoing text WITH that same TinyURL and its real SMS-part count →
   tick → **Send one SMS**. On the phone, open the TinyURL from the SMS
   (same link as step 7).
9. Record a second payment (Rs. 500) in the app. Do **not** approve its
   SMS (limit 1; leave it or press **Don't send…**). On the phone press
   **Refresh**: both payments, balance Rs. 0.00.
10. Record results in PROJECT_STATUS.md: provider answer (accepted /
    reference), the Notify.lk log entry and credits actually charged,
    next to the app's estimate; whether line breaks display correctly.

Messages older than 6 hours are not sent automatically: approve the
payment SMS within 6 hours of recording the payment.

## Afterwards

- Keep `SMS_MODE=test` and the limit of 1 until the owner decides more.
- Free TinyURL links cannot be deleted: to close the test link, press
  **Revoke all links…** on the booking (the short link then leads to
  "Link not valid").
- Backups/restore rehearsal, monitoring and the remaining Phase G items:
  docs/PHASE_G_CHECKLIST.md.

## Rollback

- App: Firebase console → Hosting → release history → Rollback.
- Functions: redeploy the previous Git commit (`--project <staging-id>`).
- The whole test: delete the staging project (Firebase console → Project
  settings → Delete project). Production and local data are unaffected.
