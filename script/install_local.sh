#!/usr/bin/env bash
set -euo pipefail

APP_PROCESS="MacPortfolioDashboard"
DISPLAY_NAME="浪理财"
EXPECTED_BUNDLE_ID="com.longwishine.MacPortfolioDashboard"
EXPECTED_VERSION="${EXPECTED_VERSION:-3.0.2}"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_APP="$ROOT_DIR/dist/$APP_PROCESS.app"
INSTALL_APP="/Applications/$DISPLAY_NAME.app"
TEMP_APP="/Applications/.$DISPLAY_NAME.app.installing"
BACKUP_APP="/Applications/.$DISPLAY_NAME.app.previous"

cd "$ROOT_DIR"

./script/build_and_run.sh --bundle

DIST_BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$DIST_APP/Contents/Info.plist")"
DIST_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$DIST_APP/Contents/Info.plist")"
if [[ "$DIST_BUNDLE_ID" != "$EXPECTED_BUNDLE_ID" || "$DIST_VERSION" != "$EXPECTED_VERSION" ]]; then
  echo "refusing local install: unexpected bundle identity $DIST_BUNDLE_ID $DIST_VERSION" >&2
  exit 1
fi

if [ -d "$INSTALL_APP" ]; then
  INSTALLED_BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$INSTALL_APP/Contents/Info.plist" 2>/dev/null || true)"
  if [[ "$INSTALLED_BUNDLE_ID" != "$EXPECTED_BUNDLE_ID" ]]; then
    echo "refusing to replace unrelated app at $INSTALL_APP" >&2
    exit 1
  fi
fi

pkill -x "$APP_PROCESS" >/dev/null 2>&1 || true
sleep 0.4

rm -rf "$TEMP_APP" "$BACKUP_APP"
ditto "$DIST_APP" "$TEMP_APP"
codesign --force --deep --sign - "$TEMP_APP" >/dev/null
codesign --verify --deep --strict "$TEMP_APP"

if [ -d "$INSTALL_APP" ]; then
  mv "$INSTALL_APP" "$BACKUP_APP"
fi

mv "$TEMP_APP" "$INSTALL_APP"

if ! /usr/bin/open -n "$INSTALL_APP"; then
  rm -rf "$INSTALL_APP"
  if [ -d "$BACKUP_APP" ]; then
    mv "$BACKUP_APP" "$INSTALL_APP"
    /usr/bin/open -n "$INSTALL_APP" || true
  fi
  echo "new build failed to launch; previous app restored" >&2
  exit 1
fi

launched=false
for _ in {1..10}; do
  if pgrep -x "$APP_PROCESS" >/dev/null; then
    launched=true
    break
  fi
  sleep 0.5
done

if [[ "$launched" != true ]]; then
  rm -rf "$INSTALL_APP"
  if [ -d "$BACKUP_APP" ]; then
    mv "$BACKUP_APP" "$INSTALL_APP"
    /usr/bin/open -n "$INSTALL_APP" || true
  fi
  echo "new build did not stay running; previous app restored" >&2
  exit 1
fi

rm -rf "$BACKUP_APP"

echo "$INSTALL_APP"
