#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)"
APP="$ROOT/build/Pult.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN/Pult" "$APP/Contents/MacOS/Pult"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
IDENTITY="${PULT_SIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ] && security find-identity -p codesigning | grep -q '"Pult Local Signing"'; then
  IDENTITY="Pult Local Signing"
fi
codesign --force --options runtime --entitlements "$ROOT/Resources/Pult.entitlements" --sign "${IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"
echo "$APP"
