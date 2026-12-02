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
echo "Скачиваю Хомяка…"
curl --max-time 120 -fL --progress-bar "$URL" -o "$TMP/Pult.zip"
ditto -x -k "$TMP/Pult.zip" "$TMP/unpacked"
codesign --verify --strict --deep "$TMP/unpacked/Pult.app"
bundle_pids() {
  ps -axo pid=,comm= | while read -r PID COMMAND; do
    case "$COMMAND" in
      "$DEST/Pult.app/Contents/"*)
        if [ "${1:-all}" = all ] || [ "$COMMAND" = "$DEST/Pult.app/Contents/MacOS/Pult" ]; then
          echo "$PID"
        fi
        ;;
    esac
  done
}
wait_for_bundle() {
  local ATTEMPTS=0
  while [ -n "$(bundle_pids "$1")" ]; do
    if [ "$ATTEMPTS" -ge 150 ]; then
      echo "Хомяк ещё работает. Завершите его и повторите установку." >&2
      exit 1
    fi
    sleep 0.2
    ATTEMPTS=$((ATTEMPTS + 1))
  done
}
if [ -n "$(bundle_pids main)" ]; then
  osascript -e 'with timeout of 20 seconds' -e 'tell application id "local.pult" to quit' -e 'end timeout'
  wait_for_bundle main
fi
SERVICE="gui/$(id -u)/local.pult.agent"
if SERVICE_INFO="$(launchctl print "$SERVICE" 2>/dev/null)"; then
  PROGRAM="$(echo "$SERVICE_INFO" | sed -n 's/^[[:space:]]*program = //p')"
  PROGRAM="${PROGRAM#\"}"
  PROGRAM="${PROGRAM%\"}"
  if [ "$PROGRAM" != "$DEST/Pult.app/Contents/MacOS/Pult" ]; then
    echo "Агент относится к другой копии Хомяка. Укажите её папку через PULT_DEST." >&2
    exit 1
  fi
  launchctl bootout "$SERVICE"
fi
wait_for_bundle all
mkdir -p "$DEST"
rm -rf "$DEST/Pult.app"
ditto "$TMP/unpacked/Pult.app" "$DEST/Pult.app"
echo "Хомяк установлен: $DEST/Pult.app"
if [ "${PULT_OPEN:-1}" = 1 ]; then
  open "$DEST/Pult.app" --args --login-installed
fi
