#!/bin/bash
# Self-update helper for Seznam.app (macOS).
# Usage: aktualizace.sh --zdroj /path/Seznam.app --cil /path/Seznam.app --pid 12345

set -euo pipefail

ZDROJ=""
CIL=""
APP_PID=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --zdroj) ZDROJ="$2"; shift 2 ;;
    --cil) CIL="$2"; shift 2 ;;
    --pid) APP_PID="$2"; shift 2 ;;
    *) shift ;;
  esac
done

LOG_DIR="${HOME}/Library/Logs/Seznam"
mkdir -p "$LOG_DIR"
LOG_FILE="${LOG_DIR}/aktualizace.log"

log() {
  echo "$(date '+%Y-%m-%d %H:%M:%S') $*" | tee -a "$LOG_FILE"
}

if [[ -z "$ZDROJ" || -z "$CIL" ]]; then
  log "ERROR: chybí --zdroj nebo --cil"
  exit 1
fi

if [[ ! -d "$ZDROJ" ]]; then
  log "ERROR: zdroj neexistuje: $ZDROJ"
  exit 1
fi

log "Start aktualizace: zdroj=$ZDROJ cil=$CIL pid=${APP_PID:-none}"

if [[ -n "$APP_PID" ]]; then
  for i in $(seq 1 60); do
    if ! kill -0 "$APP_PID" 2>/dev/null; then
      break
    fi
    sleep 0.5
  done
  # Force quit leftovers
  if kill -0 "$APP_PID" 2>/dev/null; then
    kill "$APP_PID" 2>/dev/null || true
    sleep 1
  fi
fi

# Extra wait for file locks
sleep 1

# Dart/some unzippers drop Unix execute bits → "Aplikaci nelze otevřít".
log "Obnovuji execute bity ve zdroji"
find "$ZDROJ" -type f 2>/dev/null | while read -r f; do
  if file -b "$f" 2>/dev/null | grep -qE 'Mach-O|script text|shell script'; then
    chmod +x "$f" 2>/dev/null || true
  fi
done
chmod +x "$ZDROJ/Contents/MacOS/"* 2>/dev/null || true

TMP_BACKUP="${CIL}.bak-update"
rm -rf "$TMP_BACKUP" 2>/dev/null || true

if [[ -d "$CIL" ]]; then
  if ! mv "$CIL" "$TMP_BACKUP"; then
    log "WARN: mv backup selhal, zkouším ditto přes existující bundle"
  fi
fi

if ditto "$ZDROJ" "$CIL"; then
  log "ditto OK"
  xattr -cr "$CIL" 2>/dev/null || true
  # Belt-and-suspenders after copy
  chmod +x "$CIL/Contents/MacOS/"* 2>/dev/null || true
  find "$CIL/Contents/Frameworks" -type f 2>/dev/null | while read -r f; do
    if file -b "$f" 2>/dev/null | grep -q 'Mach-O'; then
      chmod +x "$f" 2>/dev/null || true
    fi
  done
  rm -rf "$TMP_BACKUP" 2>/dev/null || true
else
  log "ERROR: ditto selhal — obnovuji zálohu"
  if [[ -d "$TMP_BACKUP" ]]; then
    rm -rf "$CIL" 2>/dev/null || true
    mv "$TMP_BACKUP" "$CIL" || true
  fi
  exit 1
fi

log "Spouštím aplikaci: $CIL"
open "$CIL"
log "Hotovo"
exit 0
