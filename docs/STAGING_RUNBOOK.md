# Staging runbook (prepared, NOT run)

Every command below changes a real Firebase/Google Cloud project. Run
nothing here without the owner's explicit approval for that step. Use a
**separate staging project**; never the production one for testing.

> The repository's default project (`.firebaserc`) is `anrbus-bd70a`, a
> real project. Always name the project explicitly with `--project`.

## 0. Before staging can work

- Owner decisions in docs/PHASE_G_CHECKLIST.md §1 (Blaze plan, region,
  staging project).
- A reviewed code change that allows `APP_ENV=staging` (today every
  callable refuses staging and production) and keeps production text
  messages refused.

## 1. Project and settings (once)

```powershell
firebase.cmd use --add                       # choose the STAGING project, alias "staging"
firebase.cmd functions:secrets:set NOTIFYLK_USER_ID   --project <staging-id>
firebase.cmd functions:secrets:set NOTIFYLK_API_KEY   --project <staging-id>
firebase.cmd functions:secrets:set SMS_TEST_RECIPIENTS --project <staging-id>
firebase.cmd functions:secrets:set TINYURL_API_TOKEN   --project <staging-id>
```
- Type secret values only at the prompt; use a NEW Notify.lk API key.
- Create `functions\.env.<staging-id>` (git-ignored) with `APP_ENV=staging`,
  `SMS_MODE=simulated` (or `test` for an approved test) and
  `CUSTOMER_LINK_BASE_URL=https://<staging-domain>/t` (HTTPS, public host)
  and `SHORT_LINKS=tinyurl`.

## 2. Rules and indexes

```powershell
firebase.cmd deploy --only firestore:rules,firestore:indexes --project <staging-id>
```
Wait until all indexes show "Enabled" in the console (21 composite,
3 field overrides).

## 3. Functions and the app

```powershell
cd functions; npm run lint; npm run build; npm test; cd ..
firebase.cmd deploy --only functions --project <staging-id>
flutter build web --release --dart-define=APP_ENV=staging
firebase.cmd hosting:channel:deploy preview --project <staging-id>
```
- The app's Firebase settings (`lib/firebase_options.dart`) must point at
  the staging project for this build (`flutterfire configure`).
- Check the security headers on the preview URL (the local emulator
  ignores them): `curl.exe -I https://<preview-url>/` and
  `curl.exe -I https://<preview-url>/t/` (customer page: no-store,
  noindex, CSP, no-referrer).

## 4. First owner

```powershell
cd functions
node scripts/bootstrap_owner.cjs --project <staging-id> --email <owner email> --name "<name>" --confirm-project <staging-id>
```
Needs Google credentials allowed to administer the project
(`gcloud auth application-default login`). Share the printed setup link
privately with the owner; it is not stored.

## 5. Backups and restore (rehearse on staging)

```powershell
gcloud firestore export gs://<staging-backup-bucket>/manual-$(Get-Date -Format yyyyMMdd-HHmm) --project <staging-id>
gcloud firestore import gs://<staging-backup-bucket>/<export-folder> --project <staging-id>
```
Then set up scheduled backups (Firestore scheduled backups or a scheduled
export) with a retention period, and write down who may restore.

## 6. Rollback

- App: Firebase console → Hosting → release history → "Rollback" on the
  previous release (or rebuild and redeploy the previous Git commit).
- Functions: redeploy the previous Git commit.
- Data: restore from the latest export (§5) only after the owner decides.
