#!/bin/bash
set -euo pipefail
URL="${PULT_ZIP_URL:-https://github.com/ffelrm/pult/releases/latest/download/Pult.zip}"
if [ -n "${PULT_DEST:-}" ]; then
  DEST="$PULT_DEST"
elif [ -d "$HOME/Applications/Pult.app" ]; then
  DEST="$HOME/Applications"
elif [ -w /Applications ]; then
  DEST="/Applications"
else
  DEST="$HOME/Applications"
fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
echo "Скачиваю Пульт…"
curl -fL --progress-bar "$URL" -o "$TMP/Pult.zip"
ditto -x -k "$TMP/Pult.zip" "$TMP/unpacked"
codesign --verify --strict --deep "$TMP/unpacked/Pult.app"
for PID in $(pgrep -x Pult || true); do
  if [ "$(ps -o comm= -p "$PID")" = "$DEST/Pult.app/Contents/MacOS/Pult" ]; then
    kill "$PID"
    while kill -0 "$PID" 2>/dev/null; do sleep 0.2; done
  fi
done
mkdir -p "$DEST"
rm -rf "$DEST/Pult.app"
ditto "$TMP/unpacked/Pult.app" "$DEST/Pult.app"
echo "Пульт установлен: $DEST/Pult.app"
if [ "${PULT_OPEN:-1}" = 1 ]; then
  open "$DEST/Pult.app"
fi
