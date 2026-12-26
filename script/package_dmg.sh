#!/usr/bin/env bash
set -euo pipefail

APP_NAME="MacPortfolioDashboard"
DISPLAY_NAME="浪理财"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/release.env"
APP_VERSION="${APP_VERSION_OVERRIDE:-$APP_VERSION}"
BUILD_VERSION="${BUILD_VERSION_OVERRIDE:-$BUILD_VERSION}"
DIST_DIR="${PORTFOLIO_DIST_DIR:-$ROOT_DIR/dist}"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
DMG_ROOT="$DIST_DIR/dmg-root"
DMG_PATH="$DIST_DIR/$DISPLAY_NAME-$APP_VERSION.dmg"
LATEST_DMG_PATH="$DIST_DIR/$DISPLAY_NAME.dmg"

cd "$ROOT_DIR"

export APP_VERSION BUILD_VERSION

./script/build_and_run.sh --bundle

rm -rf "$DMG_ROOT" "$DMG_PATH" "$LATEST_DMG_PATH"
mkdir -p "$DMG_ROOT"
cp -R "$APP_BUNDLE" "$DMG_ROOT/$DISPLAY_NAME.app"

codesign --force --deep --sign - "$DMG_ROOT/$DISPLAY_NAME.app" >/dev/null
"$DMG_ROOT/$DISPLAY_NAME.app/Contents/MacOS/$APP_NAME" --verify-heatmap-resources

hdiutil create \
  -volname "$DISPLAY_NAME" \
  -srcfolder "$DMG_ROOT" \
  -ov \
  -fs APFS \
  -format UDZO \
  "$DMG_PATH" >/dev/null

cp "$DMG_PATH" "$LATEST_DMG_PATH"

echo "$DMG_PATH"
