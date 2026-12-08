# Phase G checklist: staging, then a controlled pilot

Items marked **(prepared locally)** are done on this machine only;
everything else is open. Each item needs the owner's approval before it
touches a real Firebase project. Production text message sending stays
**disabled in code** until a reviewed change and explicit authorisation
(section 10).

Order: decisions (1) → code changes for real environments (2) → a
separate **staging** project (3-9, 11) → acceptance with ANR staff (12) →
go / no-go (13). Production follows the same steps after staging passes.

## 1. Owner decisions
- [ ] Blaze (pay-as-you-go) plan for staging and production, with budget
      alerts (Cloud Functions, schedules and exports require it).
- [ ] Separate staging and production projects (never share data).
- [ ] Region for Firestore and Functions (currently `us-central1`; a
      region nearer Sri Lanka, e.g. `asia-south1`, is faster). Firestore's
      location cannot be changed later.
- [ ] Who is the first production owner.
- [x] Payment after departure: **confirmed by ANR (2026-12-08)**.
      Authorised staff may record outstanding payments after departure,
      including after arrival, for confirmed bookings; cancelled
      bookings reject payments. On staging, check it once with a trip
      whose arrival time has passed.
- [x] Logo supplied (branding/anr_logo_settings.jpg; set in Settings).
- [ ] Company phone, address and footer for confirmations.
- [x] Customer confirmation links: REQUIRED for launch (built locally;
      see §14).
- [ ] **Hosting domain** for the app and customer links (outstanding;
      no domain is bought or configured).
- [ ] SMS: paid Notify.lk account, approved ANR sender ID, approved message
      wording; ANR to confirm any consent or regulatory requirements for
      customer SMS.

## 2. Code changes before any real project
- [x] **(prepared locally)** One environment switch `APP_ENV`
      (`demo` / `staging` / `production`) replaces the `testOnly`
      checks; staging/production write `testOnly: false` and ignore
      demo records.
- [ ] Reviewed change that actually ALLOWS `APP_ENV=staging` (every
      callable still refuses it).
- [x] **(prepared locally)** One-time owner bootstrap script:
      `functions/scripts/bootstrap_owner.cjs` (tested on the emulators).
- [ ] Keep `SMS_MODE=production` refused until section 10 is signed off.
- [x] **(prepared locally)** Logs reviewed: no passenger names, phone
      numbers, message text, setup codes or keys.

## 3. Staging authentication
- [ ] Forged, expired and other-project ID tokens are rejected by every
      callable (the emulator cannot test this).
- [ ] Disabling a staff member blocks their next action and signs them out.
- [ ] Authorised domains contain only the staging/production hosts.
- [ ] Password policy (length/complexity) set in Firebase Auth.
- [ ] Consider App Check for the callables.

## 4. Password setup links
- [ ] The owner-issued setup link opens the app's own password page on the
      real host (custom action URL / domain).
- [ ] How long a link stays valid; a used or expired link is refused.
- [ ] Issuing a new link for a forgotten password works; old links stop
      working.
- [ ] No setup code or password appears in logs, history or analytics.

## 5. Firestore rules and indexes
- [ ] Deploy `firestore.rules` and `firestore.indexes.json` to staging
      (21 composite indexes, 3 field overrides); wait until all are built.
- [ ] Rules spot-check on staging with an owner, a limited coworker and a
      disabled account (each screen loads or is refused as expected).
- [ ] Run "Update search" once if bookings existed before search.

## 6. Hosting
- [x] **(prepared locally)** Hosting settings in `firebase.json`
      (routing, security and cache headers); release build compiles.
      Headers must be checked on a staging preview (the local emulator
      ignores them). Commands: docs/STAGING_RUNBOOK.md.
- [ ] Release build of the web app on Firebase Hosting (HTTPS).
- [ ] Emulator settings are off in the release build (no
      `USE_FIREBASE_EMULATORS`).
- [ ] Cache headers so staff get new versions; a rollback to the previous
      release is rehearsed.
- [ ] Android Chrome (phone), desktop Chrome/Edge; printing from both.

## 7. Backups and restore
- [ ] Scheduled Firestore exports to a Cloud Storage bucket (and/or
      point-in-time recovery), with a retention period.
- [ ] A restore rehearsed on staging, with the steps written down.
- [ ] Who may start a restore, and how the app is paused meanwhile.

## 8. Secrets and configuration
- [ ] `NOTIFYLK_USER_ID`, `NOTIFYLK_API_KEY`, `SMS_TEST_RECIPIENTS` in
      Secret Manager per project; only the Functions service account can
      read them.
- [ ] Create a NEW Notify.lk API key for staging/production (do not reuse
      the key used in local testing).
- [ ] `SMS_MODE`, `SMS_SENDER_ID`, `SMS_TEST_DAILY_LIMIT` set per project;
      staging stays `simulated` or `test`.
- [ ] `git ls-files` contains no `.secret.local`, `.env.local` or keys.

## 9. Permissions
- [ ] Review the permission list with ANR (who may book, cancel, take
      payments, record refunds, manage the fleet, view reports, resend
      text messages); coworkers start with none.
- [ ] Rehearse adding, limiting, disabling and re-enabling a coworker.
- [ ] At least one active owner always remains.

## 10. Text messages in production (only after sign-off)
- [x] Controlled Notify.lk test: booking confirmation received on the
      approved phone (2026-12-08, recorded in PROJECT_STATUS.md).
- [ ] Still unverified with the real provider: dashboard log, credits
      per SMS, cancellation and refund SMS, Unicode messages.
- [ ] Paid account, approved ANR sender ID, credits and low-balance alert.
- [ ] Reviewed code change that allows `production` mode, plus explicit
      written authorisation from the owner.
- [ ] Cloud Scheduler runs the 5-minute retry/recovery sweep.
- [ ] Daily check of "Outcome unknown" and "Failed" messages assigned to a
      person.

## 11. Monitoring
- [ ] Alerts for Cloud Function errors, Firestore errors and budget.
- [ ] A view of text messages "Failed" / "Outcome unknown" per day.
- [ ] Logs checked for personal data before the pilot.

## 12. Customer acceptance with ANR staff
- [ ] Real bus seat layouts entered and checked against the buses.
- [ ] A full day's workflow on staging: trips, bookings, payments,
      cancellations, refunds, maintenance.
- [ ] One day's cash report matched to the cash book.
- [ ] Confirmations printed on the office printer; Tamil and Sinhala names.
- [ ] Phone use by staff; wording understood; problems recorded and fixed.
- [ ] Owner sign-off.

## 14. Customer confirmation links (required for launch)
- [ ] Domain decided and connected to Firebase Hosting (HTTPS).
- [ ] `CUSTOMER_LINK_BASE_URL=https://<domain>/t` set for the project;
      `/t` and `/t/**` route to `customerPage` (firebase.json).
- [ ] Reviewed change enabling `customerPage` on staging (refused today).
- [ ] On a real phone: the SMS link opens the page; current details
      after a payment, cancellation and refund; print/save works;
      receipts only for recorded payments.
- [ ] Headers on the real host: no-store, noindex, CSP, no-referrer;
      `robots.txt` served; no third-party requests.
- [ ] Request logs and analytics checked: no token anywhere.
- [ ] Expired and revoked links refused; request limits behave under a
      burst; consider Cloud Armor or App Check limits.
- [ ] ANR approves the page wording and receipt labels.
- [ ] TinyURL: revoke the token that was exposed in chat; create a new
      one with ONLY the "Create TinyURL" permission; set
      `TINYURL_API_TOKEN` in Secret Manager and
      `SHORT_LINKS=tinyurl`. Controlled test (test mode, owner-approved
      message) to a public HTTPS link: the SMS shows a tinyurl.com link
      that opens the booking page; revoked link → "Link not valid".
- [ ] Decide whether the TinyURL trade-off is acceptable for launch: the
      third party stores the full link; its code format is undocumented;
      free-plan links never expire and cannot be deleted. Mitigation in
      place: the 4-digit phone check and the app-side expiry/revocation.
      Alternative: an app-owned short route on the chosen domain.

## 13. Go / no-go
- [ ] All items above done or explicitly accepted as a risk by the owner.
- [ ] Deployment and rollback steps written; owner approves the date.
- [ ] Nothing is deployed without that explicit approval.
