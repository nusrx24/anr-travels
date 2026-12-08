# Staging readiness (2026-12-08)

**Where things stand:** the app works end to end on the local emulators:
bookings, payments (including after departure and arrival), cancellations
with immediate seat release, refunds, reports, maintenance, staff
permissions, simulated text messages with automatic private customer
links, and a polished customer page with confirmations and receipts. One
real SMS (a booking confirmation) was received on the approved phone in a
controlled Notify.lk test. **Nothing is online yet.**

## What remains before ANR can use the app online

### 1. Decisions and purchases (owner)
- Blaze (pay-as-you-go) plan with budget alerts.
- A separate **staging** project, then production.
- Region for Firestore and Functions (cannot be changed later).
- **Hosting domain** for the app and customer links.
- First production owner.
- Notify.lk paid account and an **approved ANR sender ID**.

### 2. Business assets (ANR)
- Official **logo**: SUPPLIED (2026-12-08). Optimized copy
  `branding/anr_logo_settings.jpg` (92 KB) set in local Settings → Logo;
  upload the same file in Settings on staging/production.
- Official **phone number**.
- Official **address**.
- **Footer** text for confirmations (optional; e.g. boarding advice).
- Approval of the SMS wording, customer page wording and receipt labels.
- Real bus seat layouts.

### 3. Code changes (reviewed, then approved)
- Allow `APP_ENV=staging` (today every function refuses anything but the
  local demo) and later production, keeping demo data out.
- Allow production text messages only after sign-off (refused in code).

### 4. Staging setup and checks (runbook: docs/STAGING_RUNBOOK.md)
- Secrets in Secret Manager (a NEW Notify.lk key), settings per project,
  `CUSTOMER_LINK_BASE_URL=https://<domain>/t`.
- Deploy rules, 21 indexes + 3 overrides, functions and the web app
  (release build).
- First owner with `functions/scripts/bootstrap_owner.cjs`.
- Real-host checks: forged/expired sign-in tokens refused; password setup
  links; security headers on the app and `/t/`; no tokens in request
  logs; request limits (consider Cloud Armor / App Check).
- Customer link on a **real phone**: SMS → page → payment → Refresh →
  receipt; print/PDF; cancellation and refund.
- Scheduled backups and a rehearsed restore; monitoring and alerts.

### 5. Acceptance with ANR staff
- A full working day on staging with real layouts and staff accounts.
- A day's cash report matched to the cash book.
- Printing on the office printer; Android phones.
- Owner sign-off, then a go/no-go decision and a planned launch date.

Details: docs/PHASE_G_CHECKLIST.md. Nothing is deployed, bought or sent
without the owner's explicit approval.
