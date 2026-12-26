#!/bin/bash

set -e

# shellcheck source=src/scripts/common/out.sh
source "$(dirname "${BASH_SOURCE[0]}")/../common/out.sh"
# Get the absolute path of the directory where *this script* resides
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Load server control functions
source "$SCRIPT_DIR/../common/server_control.sh"
source "$SCRIPT_DIR/../common/utils.sh"

# Default world is "overworld"
WORLD="overworld"
RADIUS=200000
QUIET_INTERVAL=500

# Path to latest log
LOG_FILE="$SERVER_PATH/logs/latest.log"

# Internal set of online players
declare -A ONLINE_PLAYERS

# False while the server has not yet said who is online.
PLAYERS_KNOWN=false

# Records the players online now. False when the server could not be asked, or
# counted players without naming them.
seed_online_players() {
    local info name
    local -a names=()
    info=$(_query_players) || return 1
    IFS=', ' read -r -a names <<< "${info#*$'\t'}"
    [[ "${info%%$'\t'*}" -eq 0 || ${#names[@]} -gt 0 ]] || return 1
    for name in "${names[@]}"; do
        ONLINE_PLAYERS["$name"]=1
    done
    PLAYERS_KNOWN=true
}

# Check if Chunky mod is installed
check_chunky_mod() {
    if ! find "$SERVER_PATH/mods" -maxdepth 1 -type f | grep -iE '/[^/]*c[\-_]*h[\-_]*u[\-_]*n[\-_]*k[\-_]*y[^/]*' >/dev/null; then
        error "Chunky mod is not installed."
        return 1
    fi
    return 0
}

# Check if the world is valid by checking the output of /chunky world <world>
check_world_exists() {
    world_name=$1
    send_command "/chunky world $world_name"
    log_output=$(read_log)
    if echo "$log_output" | grep -q "chunky world $world_name - Set the world target"; then
        error "World '$world_name' is not valid or does not exist."
        return 1
    fi
    return 0
}

# Start chunk loading process
start_chunk_loading() {
    info "Starting chunk loading for $WORLD with a $RADIUS block radius."
    send_command "/chunky spawn"
    send_command "/chunky radius $RADIUS"
    send_command "/chunky start"
    send_command "/chunky quiet $QUIET_INTERVAL"
}

pause_chunk_loading() {
    info "Pausing chunk loading due to players online."
    send_command "/chunky pause"
}

resume_chunk_loading() {
    info "Resuming chunk loading as no players are online."
    send_command "/chunky continue"
}

handle_player_event() {
    local player="$1"
    local action="$2"

    if [[ "$action" == "join" ]]; then
        if [[ -z "${ONLINE_PLAYERS[$player]}" ]]; then
            ONLINE_PLAYERS["$player"]=1
            echo "[EVENT] $player joined"
            if [[ ${#ONLINE_PLAYERS[@]} -eq 1 ]]; then
                pause_chunk_loading
            fi
        fi
    elif [[ "$action" == "leave" ]]; then
        local was_online=false
        if [[ -n "${ONLINE_PLAYERS[$player]}" ]]; then
            unset "ONLINE_PLAYERS[$player]"
            echo "[EVENT] $player left"
            was_online=true
        fi
        if ! $PLAYERS_KNOWN && seed_online_players; then
            unset "ONLINE_PLAYERS[$player]"
            was_online=true
        fi
        if $was_online && $PLAYERS_KNOWN && [[ ${#ONLINE_PLAYERS[@]} -eq 0 ]]; then
            resume_chunk_loading
        fi
    fi
}

# Parse arguments
while [[ $# -gt 0 ]]; do
    case "$1" in
        --world)
            WORLD="$2"
            shift 2
            ;;
        --radius)
            if [[ "$2" =~ ^[0-9]+$ ]]; then
                RADIUS="$2"
                shift 2
            else
                error "Invalid radius: $2"
                exit 1
            fi
            ;;
        --quiet)
            if [[ "$2" =~ ^[0-9]+$ ]]; then
                QUIET_INTERVAL="$2"
                shift 2
            else
                error "Invalid quiet interval: $2"
                exit 1
            fi
            ;;
        *)
            error "Unknown argument: $1"
            exit 1
            ;;
    esac
done

# Pre-run checks
check_chunky_mod || exit 1
check_world_exists "$WORLD" || exit 1

# Start chunk loading
start_chunk_loading

# Ensure latest.log exists
if [[ ! -f "$LOG_FILE" ]]; then
    info "Waiting for latest.log to be created..."
    while [[ ! -f "$LOG_FILE" ]]; do sleep 1; done
fi

# The log is followed from here, so a join or leave during the player query
# below is not lost.
LOG_OFFSET=$(_log_size)

if ! seed_online_players; then
    warn "Could not tell who is online. Chunk loading stays paused until the server answers /list after a player leaves."
    pause_chunk_loading
elif [[ ${#ONLINE_PLAYERS[@]} -gt 0 ]]; then
    info "${#ONLINE_PLAYERS[@]} player(s) online at startup."
    pause_chunk_loading
fi

# Monitor the log for join/leave events
info "Monitoring player join/leave events..."

tail -c +"$((LOG_OFFSET + 1))" -F "$LOG_FILE" | while read -r line; do
    if match_player_event "$line"; then
        handle_player_event "$PLAYER_EVENT_NAME" "$PLAYER_EVENT"
    fi
done
