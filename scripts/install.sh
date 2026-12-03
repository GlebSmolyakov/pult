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
CURRENT_UID="$(id -u)"
process_path() {
  local FILES RECORD MATCH=""
  FILES="$(lsof -a -p "$1" -d txt -Fn 2>/dev/null)" || return 1
  while IFS= read -r RECORD; do
    case "$RECORD" in
      n/*/"$2")
        RECORD="${RECORD#n}"
        if [ -n "$MATCH" ] && [ "$MATCH" != "$RECORD" ]; then
          return 1
        fi
        MATCH="$RECORD"
        ;;
    esac
  done <<< "$FILES"
  [ -n "$MATCH" ] || return 1
  echo "$MATCH"
}
bundle_pids() {
  ps -axo pid=,comm= | while read -r PID COMMAND; do
    case "$COMMAND" in
      Contents/MacOS/Pult|Contents/Helpers/PultUpdater.app/Contents/MacOS/PultUpdater|Contents/Helpers/Brath.app/Contents/MacOS/Brath)
        if [ "${1:-all}" != all ] && [ "$COMMAND" != Contents/MacOS/Pult ]; then
          continue
        fi
        if ! COMMAND="$(process_path "$PID" "$COMMAND")"; then
          PID_STATUS=0
          ps -p "$PID" -o pid= >/dev/null 2>&1 || PID_STATUS=$?
          if [ "$PID_STATUS" -eq 1 ]; then
            continue
          fi
          echo "Не удалось определить полный путь процесса $PID. Завершите Хомяка и повторите установку." >&2
          return 1
        fi
        ;;
      Contents/*) continue ;;
    esac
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
  local ATTEMPTS=0 PIDS
  while true; do
    PIDS="$(bundle_pids "$1")" || exit 1
    [ -n "$PIDS" ] || break
    if [ "$ATTEMPTS" -ge 150 ]; then
      echo "Хомяк ещё работает. Завершите его и повторите установку." >&2
      exit 1
    fi
    sleep 0.2
    ATTEMPTS=$((ATTEMPTS + 1))
  done
}
SERVICE="gui/$CURRENT_UID/local.pult.agent"
SERVICE_LOADED=0
if SERVICE_INFO="$(launchctl print "$SERVICE" 2>/dev/null)"; then
  SERVICE_LOADED=1
  PROGRAM="$(echo "$SERVICE_INFO" | sed -n 's/^[[:space:]]*program = //p')"
  PROGRAM="${PROGRAM#\"}"
  PROGRAM="${PROGRAM%\"}"
  if [ -z "$PROGRAM" ]; then
    IDENTIFIER="$(echo "$SERVICE_INFO" | sed -n 's/^[[:space:]]*program identifier = //p' | sed 's/ (mode: [0-9][0-9]*)$//')"
    BUNDLE="$(echo "$SERVICE_INFO" | sed -n 's/^[[:space:]]*parent bundle identifier = //p')"
    SERVICE_PID="$(echo "$SERVICE_INFO" | sed -n 's/^[[:space:]]*pid = //p')"
    case "$SERVICE_PID" in
      ''|*[!0-9]*) SERVICE_PID=0 ;;
    esac
    if [ "$IDENTIFIER" != Contents/MacOS/Pult ] || [ "$BUNDLE" != local.pult ] || [ "$SERVICE_PID" -le 0 ] || ! PROGRAM="$(process_path "$SERVICE_PID" Contents/MacOS/Pult)"; then
      echo "Не удалось определить копию Хомяка для агента. Запустите установленную копию и повторите установку с её папкой в PULT_DEST." >&2
      exit 1
    fi
  fi
  if [ "$PROGRAM" != "$DEST/Pult.app/Contents/MacOS/Pult" ]; then
    echo "Агент относится к другой копии Хомяка. Укажите её папку через PULT_DEST." >&2
    exit 1
  fi
fi
PIDS="$(bundle_pids main)" || exit 1
if [ -n "$PIDS" ]; then
  osascript -e 'with timeout of 20 seconds' -e 'tell application id "local.pult" to quit' -e 'end timeout'
  wait_for_bundle main
fi
if [ "$SERVICE_LOADED" = 1 ]; then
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
