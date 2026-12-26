#!/bin/bash
set -e

# shellcheck source=src/scripts/common/out.sh
source "$(dirname "${BASH_SOURCE[0]}")/common/out.sh"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common/server_control.sh"
source "$SCRIPT_DIR/common/validate.sh"

# --validate: check prerequisites without performing any action
[[ "${1:-}" == "--validate" ]] && { run_validate; exit $?; }

echo "Starting $INSTANCE_NAME server..."

SERVICE="${INSTANCE_NAME}.service"

for action in enable start; do
  if ! systemctl_cmd "$action"; then
    error "Could not $action $SERVICE. Fix the cause shown above; for details run: systemctl status $SERVICE and: journalctl -u $SERVICE -n 100"
    exit 1
  fi
done

echo "$INSTANCE_NAME server started successfully."
