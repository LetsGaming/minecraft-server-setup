#!/bin/bash
set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/common/server_control.sh"
source "$SCRIPT_DIR/common/archive_restore.sh"
source "$SCRIPT_DIR/common/utils.sh"
# Not while a backup, restore, rollback or upgrade runs (S-030): a scheduled
# restart used to stop the server in the middle of a backup. Exit 75 = busy.
acquire_operation_lock restart || exit 75

# ── Args ──
FORCE=false
WARN_TIME="${RESTART_WARN_SECONDS:-30}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --force) FORCE=true; shift ;;
    --warn=*) WARN_TIME="${1#*=}"; shift ;;
    --help)
      cat <<EOF
Usage: $0 [--force] [--warn=SECONDS]

Player-aware server restart. Skips the restart if no players are online
(unless --force is used or RESTART_SKIP_IF_EMPTY is false).

Options:
  --force          Restart even if no players are online
  --warn=SECONDS   Warning countdown (default: $WARN_TIME)
  --help           Show this help
EOF
      exit 0
      ;;
    *) echo "[ERROR] Unknown argument: $1"; exit 1 ;;
  esac
done

if ! [[ "$WARN_TIME" =~ ^[0-9]+$ ]]; then
  echo "[ERROR] --warn must be a whole number of seconds, got: $WARN_TIME"
  exit 1
fi
WARN_TIME=$((10#$WARN_TIME))

# confirm_restart <notification text>: only a server that comes back counts as
# restarted.
confirm_restart() {
  if ! wait_for_server_ready 120; then
    echo "[ERROR] $INSTANCE_NAME did not come back after the restart. Check it with: systemctl status $INSTANCE_NAME.service and: journalctl -u $INSTANCE_NAME.service -n 100" >&2
    wait_for_notifications
    exit 1
  fi
  echo "[INFO] Server restarted."
  notify_success "server_restart" "$1"
}

# ── Check if restart makes sense ──
# The process state, not the console, decides this: a hung server does not
# answer RCON and is the one that most needs the restart.
SERVER_STATE=0
server_is_running || SERVER_STATE=$?
if (( SERVER_STATE == 1 )); then
  echo "[INFO] Server is not running. Nothing to restart."
  exit 0
elif (( SERVER_STATE != 0 )); then
  echo "[ERROR] Cannot tell whether $INSTANCE_NAME is running; not restarting. Check it with: systemctl status $INSTANCE_NAME.service" >&2
  exit 1
fi

# A count that could not be read is not a count of zero: assume players are on.
PLAYER_COUNT_KNOWN=true
if ! PLAYER_COUNT=$(get_player_count 2>/dev/null); then
  PLAYER_COUNT_KNOWN=false
  PLAYER_COUNT="unknown"
  echo "[WARN] Could not tell how many players are online; treating the server as occupied."
fi

if [[ "$PLAYER_COUNT_KNOWN" == true && "$PLAYER_COUNT" -eq 0 && "$FORCE" != true && "$RESTART_SKIP_IF_EMPTY" == "true" ]]; then
  echo "[INFO] No players online. Restarting immediately (no warning needed)."
  save_and_wait 2>/dev/null || true
  systemctl_cmd restart
  confirm_restart "Server $INSTANCE_NAME restarted (no players online)."
  wait_for_notifications
  exit 0
fi

if [[ "$PLAYER_COUNT_KNOWN" == true ]]; then
  echo "[INFO] $PLAYER_COUNT player(s) online. Warning before restart..."
else
  echo "[INFO] Warning before restart..."
fi

# ── Warning phase ──
if (( WARN_TIME > 10 )); then
  local_pre_warn=$(( WARN_TIME - 5 ))
  announce "The server will §6restart§r in $WARN_TIME seconds. Please finish what you're doing."
  sleep "$local_pre_warn"
  countdown "Restart"
else
  announce "The server will §6restart§r in $WARN_TIME seconds."
  sleep "$WARN_TIME"
fi

# ── Save and restart ──
save_and_wait 2>/dev/null || true
announce "Server §6is restarting§r now!"
systemctl_cmd restart

if [[ "$PLAYER_COUNT_KNOWN" == true ]]; then
  confirm_restart "Server $INSTANCE_NAME restarted ($PLAYER_COUNT players were online)."
else
  confirm_restart "Server $INSTANCE_NAME restarted (the player count could not be read)."
fi
wait_for_notifications
