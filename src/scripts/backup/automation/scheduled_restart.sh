#!/bin/bash
set -e

# shellcheck source=src/scripts/common/out.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../common/out.sh"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../../common/load_variables.sh"

if [[ "$RESTART_ENABLED" != "true" ]]; then
  exit 0
fi

SMART_RESTART="$SCRIPT_DIR/../../smart_restart.sh"

if [[ ! -f "$SMART_RESTART" ]]; then
  error "smart_restart.sh not found at $SMART_RESTART"
  exit 1
fi

echo "[$(date +'%F %T')] Running scheduled restart..."
rc=0
bash "$SMART_RESTART" --warn="$RESTART_WARN_SECONDS" || rc=$?
if [[ $rc -eq 75 ]]; then
  echo "[$(date +'%F %T')] [WARN] This restart was SKIPPED: a backup, restore, rollback or upgrade is running. The server was not restarted." >&2
fi
exit "$rc"
