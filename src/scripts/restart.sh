#!/bin/bash

set -e

# shellcheck source=src/scripts/common/out.sh
source "$(dirname "${BASH_SOURCE[0]}")/common/out.sh"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Before anything else: a typo or --help must not restart the server.
USAGE="Usage: $0 [--force] [--validate] [--help]"
VALIDATE=false
for arg in "$@"; do
  case "$arg" in
    --validate) VALIDATE=true ;;
    --force) ;; # this script always restarts
    --help|-h) echo "$USAGE"; exit 0 ;;
    *)
      error "Unknown argument: $arg. Nothing was done."
      echo "$USAGE" >&2
      exit 64
      ;;
  esac
done

source "$SCRIPT_DIR/common/server_control.sh"
source "$SCRIPT_DIR/common/validate.sh"
source "$SCRIPT_DIR/common/utils.sh"
# Not while a backup, restore, rollback or upgrade runs (S-030): a scheduled
# restart used to stop the server in the middle of a backup. Exit 75 = busy.
acquire_operation_lock restart || exit 75

# --validate: check prerequisites without performing any action
$VALIDATE && { run_validate; exit $?; }

echo "Starting server restart script..."

# Notify all users the server will restart in 30 seconds
announce "The server will §6restart§r in 30 seconds. Please finish what you're doing."

# Wait for 25 seconds
sleep 25

# Countdown from 5 to 1 seconds with red color for countdown
countdown "Restart"

# Send save command and wait for completion
# A save that is not confirmed must not stop the shutdown (S-012): players
# were already warned, and systemd's stop saves the world on its way down.
save_and_wait || warn "The save was not confirmed; continuing, the server saves again as it stops."

# Send restart message
announce "Server §6is restarting§r now!"

# Restart the server
systemctl_cmd restart

echo "Server restart initiated."
