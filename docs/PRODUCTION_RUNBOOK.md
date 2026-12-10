# Production runbook: ANR's live trial (`anrbus-bd70a`)

Plan and decisions: docs/PRODUCTION_PLAN.md. Every step below changes
ANR's REAL project or costs money: run each one **only after the owner's
"go" for that step**. Every command names `--project anrbus-bd70a`; there
is no default project any more (`.firebaserc`), so nothing reaches it by
accident. No customer SMS is sent before step 17.

## Prepared on the laptop (Phase 1, 2026-12-10)

- Server: production is allowed ONLY in `anrbus-bd70a`, deployed, with
  `APP_ENV=production` (functions/src/environment.ts `productionAllowed`;
  never on an emulator or another project).
- Text messages: `SMS_MODE=production` sends to customers only there, with
  no per-message approval but a **hard daily limit** (`SMS_DAILY_LIMIT`,
  10; all staff together; counted when claimed). Past it: "Not sent:
  today's text message limit was reached". No links in messages.
- Owner: Home → Today → **Text messages "3 of 10"**, this month's messages
  and SMS parts; More → Text messages → **Check Notify.lk account**.
- App: only a build with `APP_ENV=production` uses the real project
  (lib/firebase_options_production.dart); a build without an environment
  refuses to start. Staff password-setup links point at
  `https://anrbus-bd70a.web.app/`.
- Android: app ID `lk.anrtravels.staff`, signed with ANR's key only
  (android/app/build.gradle.kts); demo builds keep the old ID.
- `scripts/build-production.ps1`: builds `build\web_production` (+
  `firebase.production.json`) and `dist\ANR-Travels-Staff.apk`. Builds
  only. The local demo (`build\web`, demo APK) is unaffected.
- Database location: `nam5` (USA, fixed); functions run in `us-central1`
  next to it.

## Server settings

`functions/.env.anrbus-bd70a` (not in Git; no secrets; recreate from here):

```
APP_ENV=production
SMS_MODE=simulated
SMS_DAILY_LIMIT=10
SMS_TEST_DAILY_LIMIT=1
SMS_SENDER_ID=NotifyDEMO
SHORT_LINKS=none
```

Secrets (Secret Manager), typed by the owner in their own terminal (the
value is asked hidden; never paste it into chat):

```powershell
firebase.cmd functions:secrets:set NOTIFYLK_USER_ID --project anrbus-bd70a
firebase.cmd functions:secrets:set NOTIFYLK_API_KEY --project anrbus-bd70a     # the NEW key
firebase.cmd functions:secrets:set SMS_TEST_RECIPIENTS --project anrbus-bd70a  # owner's mobile, for step 16
firebase.cmd functions:secrets:set TINYURL_API_TOKEN --project anrbus-bd70a    # type: not-set (no links)
```

## Steps

| # | Who | Step |
|---|---|---|
| 1 | Owner | Firebase console → `anrbus-bd70a` → **Upgrade to Blaze** (a billing account with a card) → Google Cloud → Billing → Budgets → **USD 5 alert** (emails; does not stop spending) |
| 2 | Owner | Notify.lk: **new API key** (the old one appeared in chat), credits for the trial, request sender name **ANR Travels** |
| 3 | Owner | `.\scripts\android-keystore.ps1` → copy `%USERPROFILE%\ANR-keys\anr-staff-release.jks` to two safe places; password in a password manager |
| 4 | Claude | Lock the database first: `firebase.cmd deploy --only firestore:rules,firestore:indexes --project anrbus-bd70a`; wait until all indexes are built (console → Firestore → Indexes) |
| 5 | Claude | Protection and daily backups (7 days kept): `gcloud firestore databases update --database="(default)" --delete-protection --project anrbus-bd70a` and `gcloud firestore backups schedules create --database="(default)" --recurrence=daily --retention=7d --project anrbus-bd70a` |
| 6 | Owner | Console → Authentication → Sign-in method → **Email/Password** → Enable |
| 7 | Owner | The four secrets above |
| 8 | Claude | `cd functions; npm test` (all pass), then `firebase.cmd deploy --only functions --project anrbus-bd70a` (SMS still simulated) |
| 9 | Claude | Register the staff app: `firebase.cmd apps:create ANDROID "ANR Staff" --package-name lk.anrtravels.staff --project anrbus-bd70a`; put its app ID in `productionAndroidAppId` (lib/firebase_options_production.dart) |
| 10 | Owner | `.\scripts\build-production.ps1` (types the key password) |
| 11 | Claude | `firebase.cmd deploy --config firebase.production.json --only hosting --project anrbus-bd70a` → `https://anrbus-bd70a.web.app` |
| 12 | Owner | `gcloud auth application-default login`, then `cd functions; node scripts/bootstrap_owner.cjs --project anrbus-bd70a --email <owner email> --name "<name>" --confirm-project anrbus-bd70a`; open the printed setup link **in Safari on the iPhone**, set a strong password; Share → **Add to Home Screen** |
| 13 | Owner | In the app: Settings → Company (name, phones, address, logo); buses and seat layouts; routes; fares; trips (or Claude loads them from a sheet) |
| 14 | Owner | More → Staff → add each person with only the access they need → setup link → they set a strong password, then install `dist\ANR-Travels-Staff.apk` (Android asks to allow installing from that source once) |
| 15 | Owner + staff | Check with no customers: iPhone (Safari app) and one Android phone: sign in, book, pay, cancel seats, print/share a confirmation, Home figures |
| 16 | Claude, then owner | One real SMS to the owner only: `SMS_MODE=test` in the settings file → deploy functions → owner books on his own number → Text messages → **Send this test message…** → received? Note Notify.lk credits used |
| 17 | Claude | **Go live:** `SMS_MODE=production` (and `SMS_SENDER_ID` once Notify.lk approves the name) → deploy functions. Home shows "Text messages 0 of 10" |

## During the trial (owner, daily)

- Home → Text messages: used today (of 10) and this month (messages, SMS
  parts). More → Text messages → "Outcome unknown" / "Failed" → check the
  Notify.lk log before sending again; **Check Notify.lk account** for the
  balance.
- The budget email (if any) and Firebase console → Usage and billing.
- A new staff app version: raise `version:` in pubspec.yaml (e.g.
  `1.0.1+2`), run step 10, share the new APK (same key, so it updates).

## Stop or undo

- Stop all text messages at once: `SMS_MODE=simulated` → deploy functions.
- Web app: Firebase console → Hosting → release history → **Rollback**.
- Server: deploy the previous Git commit's functions
  (`--project anrbus-bd70a`).
- Data: a daily backup restores into a NEW database
  (`gcloud firestore databases restore --source-backup=<backup> --destination-database=<new-name> --project anrbus-bd70a`);
  decide with Claude before using it.
