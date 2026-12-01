#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
DRY=0
case "${1:-}" in
  "") ;;
  --dry-run) DRY=1 ;;
  *) echo "использование: scripts/release.sh [--dry-run]" >&2; exit 2 ;;
esac
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
TAG="v$VERSION"
DIST="$ROOT/build/release"
APP="$DIST/Pult.app"
ZIP="$DIST/Pult-$VERSION.zip"
PROFILE="${PULT_NOTARY_PROFILE:-pult-notary}"

if [ "$DRY" = 0 ]; then
  if [ -n "$(git status --porcelain)" ]; then
    echo "в дереве есть незакоммиченные правки" >&2; exit 1
  fi
  if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
    echo "тег $TAG уже есть: поднимите CFBundleShortVersionString в Resources/Info.plist" >&2; exit 1
  fi
  IDENTITY="${PULT_RELEASE_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -n 1)}"
  if [ -z "$IDENTITY" ]; then
    echo "в связке ключей нет сертификата «Developer ID Application», см. docs/release.md" >&2; exit 1
  fi
  export PULT_SIGN_IDENTITY="$IDENTITY" PULT_TIMESTAMP=1
fi

rm -rf "$DIST"
PULT_APP="$APP" PULT_WITH_SEED=0 "$ROOT/scripts/build.sh"

EXTRA="$(cd "$APP" && find . -type f ! -path ./Contents/MacOS/Pult ! -path ./Contents/Info.plist ! -path ./Contents/_CodeSignature/CodeResources)"
if [ -n "$EXTRA" ]; then
  echo "в сборке лишние файлы, выпуск остановлен:" >&2
  echo "$EXTRA" >&2
  exit 1
fi
codesign --verify --strict --deep "$APP"
ditto -c -k --norsrc --keepParent "$APP" "$ZIP"

if [ "$DRY" = 1 ]; then
  echo "пробная сборка без подписи Apple: $ZIP"
  shasum -a 256 "$ZIP"
  exit 0
fi

RESULT="$DIST/notary.json"
if ! xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait --output-format json > "$RESULT"; then
  cat "$RESULT" >&2
  exit 1
fi
STATUS="$(plutil -extract status raw -o - "$RESULT")"
if [ "$STATUS" != Accepted ]; then
  xcrun notarytool log "$(plutil -extract id raw -o - "$RESULT")" --keychain-profile "$PROFILE" >&2 || true
  echo "Apple не приняла сборку: $STATUS" >&2
  exit 1
fi
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl --assess --type execute -vv "$APP" > "$DIST/spctl.txt" 2>&1
if ! grep -q "Notarized Developer ID" "$DIST/spctl.txt"; then
  cat "$DIST/spctl.txt" >&2
  echo "macOS не видит проверку Apple" >&2
  exit 1
fi
rm -f "$ZIP"
ditto -c -k --norsrc --keepParent "$APP" "$ZIP"
echo "$ZIP"
shasum -a 256 "$ZIP"
echo "дальше: gh release create $TAG \"$ZIP\" --title \"Пульт $VERSION\" --notes-file <заметки>"
