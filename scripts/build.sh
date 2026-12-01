#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)"
APP="${PULT_APP:-$ROOT/build/Pult.app}"
case "$APP" in
  *.app) ;;
  *) echo "PULT_APP должен оканчиваться на .app" >&2; exit 2 ;;
esac
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN/Pult" "$APP/Contents/MacOS/Pult"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
if [ "${PULT_WITH_SEED:-1}" = 1 ] && [ -f "$ROOT/local/layout-seed.txt" ]; then
  mkdir -p "$APP/Contents/Resources"
  cp "$ROOT/local/layout-seed.txt" "$APP/Contents/Resources/layout-seed.txt"
fi
IDENTITY="${PULT_SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ] && security find-identity -p codesigning | grep -q '"Pult Local Signing"'; then
  IDENTITY="Pult Local Signing"
fi
TIMESTAMP=""
if [ "${PULT_TIMESTAMP:-0}" = 1 ]; then
  TIMESTAMP="--timestamp"
fi
codesign --force --options runtime $TIMESTAMP --entitlements "$ROOT/Resources/Pult.entitlements" --sign "${IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"
echo "$APP"
