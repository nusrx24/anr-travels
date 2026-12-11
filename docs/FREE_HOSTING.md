# Cloudflare Worker hosting

The existing Cloudflare Worker serves both the Flutter web app and its API.
It uses the `functions/src` business handlers, Firebase Authentication, and
the existing Firestore project. Firestore is accessed from the Worker over
the REST API; no Node hosting service or local service-account file is used.

## Build and deploy

The GitHub Actions workflow builds Flutter web with
`APP_WEB_URL` and `SERVER_URL` set to:

```text
https://anr-travels.anrtravelsevr26.workers.dev
```

It then deploys `build/web_production` and the Worker entry point with
Wrangler. A push to `main` or a manual run of **Deploy Flutter web to
Cloudflare Workers** starts the workflow.

For a local production build:

```powershell
.\scripts\build-production.ps1 -Only web
```

That command builds only. It does not deploy. The GitHub Actions workflow is
the deployment path.

## Worker configuration

The Worker uses these non-secret settings from `wrangler.jsonc`:

- `APP_ENV=production`
- `GCLOUD_PROJECT=anrbus-bd70a`
- `APP_WEB_URL` and `SERVER_URL` set to the Worker URL
- `ALLOWED_ORIGINS` set to the exact Worker origin
- `CUSTOMER_LINK_BASE_URL` set to `<Worker origin>/t`

Store credentials as Cloudflare Worker Secrets, never in source control,
Flutter assets, or GitHub Actions logs. The service-account JSON is provided
at runtime as `GOOGLE_SERVICE_ACCOUNT_JSON`; it is not a file path.

For deployment, add these **GitHub Actions repository secrets**:

- `CLOUDFLARE_ACCOUNT_ID`
- `CLOUDFLARE_API_TOKEN`

For the API to connect to Firebase, add this **Cloudflare Worker Secret**:

- `GOOGLE_SERVICE_ACCOUNT_JSON` (the complete service-account JSON contents)

For SMS, add these Worker Secrets only when configuring the SMS provider:

- `NOTIFYLK_USER_ID`
- `NOTIFYLK_API_KEY`
- `SMS_TEST_RECIPIENTS`
- `TINYURL_API_TOKEN` (only if TinyURL links are enabled)

The Worker schedules queued-message processing with a five-minute Cron
Trigger. `/health` returns `ok`; callable API requests use the Firebase
callable request format and require a valid Firebase ID token where the
existing handler requires sign-in.

## Before enabling SMS

- Keep SMS in simulated/test mode until the Firebase project and server-side
  permissions have been verified.
- Configure Notify.lk credentials only as Worker Secrets.
- Keep approved test recipients restricted to the owner's approved number.
- Verify one approved test message before enabling production sending.
- Keep the existing daily production SMS limit in place.

Free-tier quotas and third-party SMS credits are not guaranteed to be
unlimited or permanently free.
