#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
MODE=apple
case "${1:-}" in
  "") ;;
  --local) MODE=local ;;
  --dry-run) MODE=dry ;;
  *) echo "использование: scripts/release.sh [--local | --dry-run]" >&2; exit 2 ;;
esac
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"
TAG="v$VERSION"
DIST="$ROOT/build/release"
APP="$DIST/Pult.app"
ZIP="$DIST/Pult.zip"
PROFILE="${PULT_NOTARY_PROFILE:-pult-notary}"

if [ "$MODE" != dry ]; then
  if [ -n "$(git status --porcelain)" ]; then
    echo "в дереве есть незакоммиченные правки" >&2; exit 1
  fi
  if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
    echo "тег $TAG уже есть: поднимите CFBundleShortVersionString в Resources/Info.plist" >&2; exit 1
  fi
fi
if [ "$MODE" = apple ]; then
  IDENTITY="${PULT_RELEASE_IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -n 1)}"
  if [ -z "$IDENTITY" ]; then
    echo "в связке ключей нет сертификата «Developer ID Application», см. docs/release.md" >&2; exit 1
  fi
  export PULT_SIGN_IDENTITY="$IDENTITY" PULT_TIMESTAMP=1
fi
if [ "$MODE" = local ]; then
  IDENTITY="${PULT_SIGN_IDENTITY:-Pult Local Signing}"
  if ! security find-identity -p codesigning | grep -q "\"$IDENTITY\""; then
    echo "нет сертификата «$IDENTITY»: без постоянной подписи macOS забудет разрешения после обновления" >&2; exit 1
  fi
  export PULT_SIGN_IDENTITY="$IDENTITY"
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

if [ "$MODE" = apple ]; then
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
fi

echo "$ZIP"
shasum -a 256 "$ZIP"
case "$MODE" in
  apple) echo "дальше: gh release create $TAG \"$ZIP\" --title \"Пульт $VERSION\" --notes-file <заметки>" ;;
  local) echo "дальше: gh release create $TAG \"$ZIP\" --title \"Пульт $VERSION, бета без подписи Apple\" --notes-file <заметки>" ;;
  dry) echo "пробная сборка, не для выпуска" ;;
esac
