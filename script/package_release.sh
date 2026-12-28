#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"
source release.env
export PORTFOLIO_DIST_DIR="${PORTFOLIO_DIST_DIR:-$ROOT_DIR/dist}"
export UNIVERSAL_BUILD="${UNIVERSAL_BUILD:-1}"
./script/package_dmg.sh
OUT="$PORTFOLIO_DIST_DIR/release"
mkdir -p "$OUT"
ARCHIVE="$OUT/langlicai-macos-$APP_VERSION.zip"
ditto -c -k --sequesterRsrc --keepParent "$PORTFOLIO_DIST_DIR/dmg-root/浪理财.app" "$ARCHIVE"
python3 - "$ARCHIVE" "$OUT" "$APP_VERSION" "$BUILD_VERSION" <<'PY'
import hashlib,json,pathlib,sys
archive,out,version,build=sys.argv[1:]
p=pathlib.Path(archive)
h=hashlib.sha256()
with p.open("rb") as f:
    for chunk in iter(lambda:f.read(1048576), b""): h.update(chunk)
manifest=dict(schema=1,version=version,build=int(build),archiveSHA256=h.hexdigest(),archiveBytes=p.stat().st_size,minimumOS="14.0")
(pathlib.Path(out)/"manifest.json").write_text(json.dumps(manifest,sort_keys=True,separators=(",",":")))
PY
if [[ -z "${MAC_UPDATE_SIGNING_KEY:-}" ]]; then
  echo "Missing MAC_UPDATE_SIGNING_KEY" >&2
  exit 1
fi
SIGNER="$PORTFOLIO_DIST_DIR/update-signer"
cp script/sign_update.swift "$PORTFOLIO_DIST_DIR/main.swift"
swiftc Sources/UpdateCore/UpdateRelease.swift "$PORTFOLIO_DIST_DIR/main.swift" -o "$SIGNER"
"$SIGNER" "$OUT"
VERIFY_DIR="$(mktemp -d "$PORTFOLIO_DIST_DIR/verify.XXXXXX")"
ditto -x -k "$ARCHIVE" "$VERIFY_DIR"
VERIFIED_APP="$VERIFY_DIR/浪理财.app"
codesign --verify --deep --strict --verbose=2 "$VERIFIED_APP"
for binary in \
  "$VERIFIED_APP/Contents/MacOS/MacPortfolioDashboard" \
  "$VERIFIED_APP/Contents/MacOS/MacUpdateInstaller"; do
  architectures="$(lipo -archs "$binary")"
  [[ " $architectures " == *" arm64 "* && " $architectures " == *" x86_64 "* ]] || {
    echo "Expected arm64 and x86_64 in $binary, found: $architectures" >&2
    exit 1
  }
done
"$VERIFIED_APP/Contents/MacOS/MacPortfolioDashboard" --verify-heatmap-resources
python3 -c 'import shutil,sys; shutil.rmtree(sys.argv[1])' "$VERIFY_DIR"
cp "$PORTFOLIO_DIST_DIR/浪理财-$APP_VERSION.dmg" "$OUT/langlicai-macos-$APP_VERSION.dmg"
(cd "$OUT" && shasum -a 256 "langlicai-macos-$APP_VERSION.zip" "langlicai-macos-$APP_VERSION.dmg" > SHA256SUMS)
echo "Release assets: $OUT"
