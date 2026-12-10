#!/usr/bin/env bash
set -euo pipefail

readonly FLUTTER_VERSION="3.44.2"

: "${APP_WEB_URL:?Set the production app URL in the CI variables}"
: "${SERVER_URL:?Set the Render server URL in the CI variables}"
if ! command -v flutter >/dev/null 2>&1; then
  echo "Flutter SDK ${FLUTTER_VERSION} must be installed before this build." >&2
  exit 1
fi
if ! flutter --version | grep -Fq "Flutter ${FLUTTER_VERSION} "; then
  echo "This build requires Flutter ${FLUTTER_VERSION}." >&2
  exit 1
fi

case "$APP_WEB_URL" in
  https://*) ;;
  *) echo "APP_WEB_URL must start with https://" >&2; exit 1 ;;
esac
case "$SERVER_URL" in
  https://*) ;;
  *) echo "SERVER_URL must start with https://" >&2; exit 1 ;;
esac

APP_WEB_URL="${APP_WEB_URL%/}"
SERVER_URL="${SERVER_URL%/}"

flutter --version
flutter config --no-analytics
flutter pub get
flutter build web --release --no-web-resources-cdn \
  -o build/web_production \
  --dart-define=APP_ENV=production \
  --dart-define="APP_WEB_URL=${APP_WEB_URL}/" \
  --dart-define="SERVER_URL=${SERVER_URL}"

for required in index.html main.dart.js; do
  if [ ! -f "build/web_production/${required}" ]; then
    echo "Flutter build did not produce build/web_production/${required}" >&2
    exit 1
  fi
done

if ! grep -Fq "anrbus-bd70a" build/web_production/main.dart.js; then
  echo "Build is not configured for ANR production Firebase." >&2
  exit 1
fi
if ! grep -Fq "$SERVER_URL" build/web_production/main.dart.js; then
  echo "Build does not contain the configured Render server URL." >&2
  exit 1
fi

echo "Flutter production assets are ready in build/web_production."
