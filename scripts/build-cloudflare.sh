#!/usr/bin/env bash
set -euo pipefail

readonly WORKER_URL="https://anr-travels.anrtravelsevr26.workers.dev"

: "${APP_WEB_URL:?Set APP_WEB_URL in the deployment workflow}"
: "${SERVER_URL:?Set SERVER_URL in the deployment workflow}"

if [[ "$APP_WEB_URL" != "$WORKER_URL" || "$SERVER_URL" != "$WORKER_URL" ]]; then
  echo "APP_WEB_URL and SERVER_URL must both be ${WORKER_URL}." >&2
  exit 1
fi

flutter pub get
flutter build web --release --no-web-resources-cdn \
  -o build/web_production \
  --dart-define=APP_ENV=production \
  --dart-define="APP_WEB_URL=${APP_WEB_URL}/" \
  --dart-define="SERVER_URL=${SERVER_URL}"

for required in index.html flutter_bootstrap.js main.dart.js; do
  if [[ ! -f "build/web_production/${required}" ]]; then
    echo "Flutter build did not produce build/web_production/${required}" >&2
    exit 1
  fi
done

if ! grep -Fq "anrbus-bd70a" build/web_production/main.dart.js; then
  echo "Build is not configured for ANR production Firebase." >&2
  exit 1
fi
if ! grep -Fq "$SERVER_URL" build/web_production/main.dart.js; then
  echo "Build does not contain the configured Worker API URL." >&2
  exit 1
fi

echo "Flutter production assets are ready in build/web_production."
