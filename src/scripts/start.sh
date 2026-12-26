#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common/server_control.sh"
source "$SCRIPT_DIR/common/validate.sh"

# --validate: check prerequisites without performing any action
[[ "${1:-}" == "--validate" ]] && { run_validate; exit $?; }

echo "Starting $INSTANCE_NAME server..."

SERVICE="${INSTANCE_NAME}.service"

for action in enable start; do
  if ! systemctl_cmd "$action"; then
    echo "[ERROR] Could not $action $SERVICE. Fix the cause shown above; for details run: systemctl status $SERVICE and: journalctl -u $SERVICE -n 100" >&2
    exit 1
  fi
done

echo "$INSTANCE_NAME server started successfully."
