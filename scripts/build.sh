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
codesign --force --options runtime --entitlements "$ROOT/Resources/Pult.entitlements" --sign "${PULT_SIGN_IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"
echo "$APP"
