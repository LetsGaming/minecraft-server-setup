#!/bin/bash

set -e

# Get the absolute path of the directory where *this script* resides
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Load the server_control.sh script from the common directory
source "$SCRIPT_DIR/../common/server_control.sh"
source "$SCRIPT_DIR/../common/archive_restore.sh"

# Get the server running status and player list. RCON, the screen session and
# systemd all count (S-030): a server reachable only by RCON is running too.
_running_rc=0
server_is_running || _running_rc=$?

# --porcelain: the same answer as key=value lines, for other scripts.
if [[ "${1:-}" == "--porcelain" ]]; then
    state=unknown
    players=unknown
    names=""
    if [[ "$_running_rc" -eq 1 ]]; then
        state=stopped
        players=0
    elif [[ "$_running_rc" -eq 0 ]]; then
        state=running
        if info=$(_query_players); then
            players="${info%%$'\t'*}"
            names="${info#*$'\t'}"
        fi
    fi
    printf 'state=%s\nplayers=%s\nnames=%s\n' "$state" "$players" "$names"
    exit 0
fi
if [[ "$_running_rc" -ne 0 ]]; then
    SERVER_RUNNING="Not Running"
    PLAYER_LIST="Server is not running, no player list available."
else
    SERVER_RUNNING="Running"
    PLAYER_LIST=$(get_player_list) || PLAYER_LIST="unknown (the server did not answer /list)"
    if [[ "$PLAYER_LIST" == unknown* ]] && ! _use_rcon; then
        PLAYER_LIST="unknown (the server did not answer /list; RCON gives a reliable answer, see SERVER_CONTROL.USE_RCON)"
    fi
fi

# Create status message
MESSAGE="Server Status: $SERVER_RUNNING\n"
if [ "$SERVER_RUNNING" == "Running" ]; then
    MESSAGE+="| Player List: "
    if [ -z "$PLAYER_LIST" ]; then
        MESSAGE+="No players online.\n"
    else
        MESSAGE+="$PLAYER_LIST\n"
    fi
fi

# Display status
echo -e "$MESSAGE"
