#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
BUILD_CONFIGURATION="${BUILD_CONFIGURATION:-release}"
if [[ "$MODE" == "--debug" || "$MODE" == "debug" ]]; then
  BUILD_CONFIGURATION="debug"
fi
APP_NAME="MacPortfolioDashboard"
BUNDLE_ID="com.longwishine.MacPortfolioDashboard"
MIN_SYSTEM_VERSION="14.0"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/release.env"
APP_VERSION="${APP_VERSION_OVERRIDE:-$APP_VERSION}"
BUILD_VERSION="${BUILD_VERSION_OVERRIDE:-$BUILD_VERSION}"
DIST_DIR="${PORTFOLIO_DIST_DIR:-$ROOT_DIR/dist}"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_BINARY="$APP_MACOS/$APP_NAME"
INFO_PLIST="$APP_CONTENTS/Info.plist"
RESOURCE_BUNDLE_NAME="MacPortfolioDashboard_MacPortfolioDashboard.bundle"
ICON_SOURCE="$ROOT_DIR/Sources/MacPortfolioDashboard/Resources/Brand/AppIcon-Dark.icns"
ICON_FILE="$APP_RESOURCES/AppIcon.icns"

cd "$ROOT_DIR"
BUILD_FLAGS=(-c "$BUILD_CONFIGURATION")
if [[ "${UNIVERSAL_BUILD:-0}" == 1 ]]; then BUILD_FLAGS+=(--arch arm64 --arch x86_64); fi
swift build "${BUILD_FLAGS[@]}" -debug-info-format none
BUILD_DIR="$(swift build "${BUILD_FLAGS[@]}" --show-bin-path)"
BUILD_BINARY="$BUILD_DIR/$APP_NAME"

if [[ "$MODE" != "--bundle" && "$MODE" != "bundle" ]]; then
  pkill -x "$APP_NAME" >/dev/null 2>&1 || true
fi
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_MACOS" "$APP_RESOURCES"
cp "$BUILD_BINARY" "$APP_BINARY"
chmod +x "$APP_BINARY"
cp "$BUILD_DIR/MacUpdateInstaller" "$APP_MACOS/MacUpdateInstaller"
chmod +x "$APP_MACOS/MacUpdateInstaller"

cp "$ICON_SOURCE" "$ICON_FILE"

if [ -d "$BUILD_DIR/$RESOURCE_BUNDLE_NAME" ]; then
  cp -R "$BUILD_DIR/$RESOURCE_BUNDLE_NAME" "$APP_RESOURCES/"
fi

cat >"$INFO_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>$APP_NAME</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleName</key>
  <string>浪理财</string>
  <key>CFBundleDisplayName</key>
  <string>浪理财</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleShortVersionString</key>
  <string>$APP_VERSION</string>
  <key>CFBundleVersion</key>
  <string>$BUILD_VERSION</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key>
      <string>$BUNDLE_ID.OneDrive</string>
      <key>CFBundleURLSchemes</key>
      <array><string>com.langlicai.portfolio</string></array>
    </dict>
  </array>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_SYSTEM_VERSION</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>NSMicrophoneUsageDescription</key>
  <string>用于语音记账和理财师对话，将您的语音转换为可确认的文字。</string>
  <key>NSSpeechRecognitionUsageDescription</key>
  <string>用于识别买入、卖出、入金、出金记账内容和理财师问题，均在手动确认后提交。</string>
</dict>
</plist>
PLIST

open_app() {
  /usr/bin/open -n "$APP_BUNDLE"
}

case "$MODE" in
  --bundle|bundle)
    ;;
  run)
    open_app
    ;;
  --debug|debug)
    lldb -- "$APP_BINARY"
    ;;
  --logs|logs)
    open_app
    /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\""
    ;;
  --telemetry|telemetry)
    open_app
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
    ;;
  --verify|verify)
    open_app
    sleep 1
    pgrep -x "$APP_NAME" >/dev/null
    ;;
  *)
    echo "usage: $0 [run|--bundle|--debug|--logs|--telemetry|--verify]" >&2
    exit 2
    ;;
esac
