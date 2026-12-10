# Free hosting deployment

The app can run the existing 26 callable actions on a free Node.js web
service instead of Firebase Cloud Functions. The service reuses the Firebase
Admin SDK, validates the caller's Firebase ID token, and runs the same
server-side permissions and Firestore transactions.

## Deploy the Flutter web app

Build and deploy the web app to a static host:

```powershell
flutter build web --release --dart-define=APP_ENV=production --dart-define=SERVER_URL=https://your-server.example
```

`SERVER_URL` must be the HTTPS origin of the Node.js server, with no trailing
slash. Set `ALLOWED_ORIGINS` on the server to the exact web-app origins,
including `https://`, and separated by commas.

The existing Firebase web settings remain in
`lib/firebase_options_production.dart`. The app still uses Firebase Auth and
Firestore directly, so Authentication and Firestore remain in Firebase.

## Deploy the Node.js server

From a Node.js host such as Render:

1. Set the repository root to `anr_travels/functions`.
2. Build command: `npm ci && npm run build`.
3. Start command: `npm start`.
4. Set these environment variables:

| Variable | Purpose |
|---|---|
| `APP_ENV` | `production` or `staging` |
| `ALLOWED_ORIGINS` | Exact HTTPS origins allowed to call the server |
| `SWEEP_TOKEN` | Random secret of at least 24 characters |
| `GOOGLE_APPLICATION_CREDENTIALS` | Service-account JSON path, if the host requires it |

Firebase Admin credentials may instead be supplied by the hosting provider
through a service-account environment or secret. Never commit credentials.

For Firebase projects, create a service account with only the permissions
needed to verify Auth users and access the project Firestore. Store its JSON
as a secret and expose it to the server according to the host's
instructions.

## Message sweeps

Firebase triggers and scheduled functions require a paid plan. The Node.js
server sends queued text messages in two ways:

- It starts a short sweep after every successful callable action.
- A hosted cron job calls `POST /sweep` every five minutes with:

```text
X-Sweep-Token: <SWEEP_TOKEN>
```

The `/sweep` endpoint uses constant-time secret comparison and returns 403
when the token is wrong.

Health check: `GET /health`

## Before a real launch

- Keep production callables and SMS sending disabled until the staged
  environment passes the review checklist.
- Configure Notify.lk credentials only as hosting secrets.
- Do not expose `SWEEP_TOKEN`, service-account JSON or app secrets in the
  Flutter build.
- Verify that token-authenticated requests work without CORS errors.
- Check `/health`, a read action, a write action, and the `/sweep` route.
