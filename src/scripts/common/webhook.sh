#!/bin/bash
# Webhook notification helper
# Sources variables from load_variables.sh and sends notifications
# Usage: source webhook.sh; notify "event_type" "message" ["title"]

# shellcheck source=src/scripts/common/out.sh
source "$(dirname "${BASH_SOURCE[0]}")/out.sh"
# Avoid re-sourcing
if [[ -n "${_WEBHOOK_LOADED:-}" ]]; then return 0 2>/dev/null || true; fi
_WEBHOOK_LOADED=1

_WEBHOOK_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Load webhook config if not already loaded
if [[ -z "${WEBHOOK_URL:-}" ]]; then
  if [[ -f "$_WEBHOOK_SCRIPT_DIR/variables.txt" ]]; then
    source "$_WEBHOOK_SCRIPT_DIR/variables.txt"
  fi
fi

# Check if an event type should trigger a notification
_event_enabled() {
  local event="$1"
  # If WEBHOOK_EVENTS is not set, all events are enabled
  if [[ -z "${WEBHOOK_EVENTS:-}" ]]; then
    return 0
  fi
  echo "$WEBHOOK_EVENTS" | grep -qw "$event"
}

# Send a webhook notification
# Args: event_type message [title] [color]
#
# JSON is built with jq (--arg / --argjson) rather than heredoc string
# interpolation. Heredoc interpolation embeds shell variables directly into
# the JSON text, so a message containing " or \ produces malformed JSON and
# a crafted player-triggered message could inject arbitrary JSON fields.
# jq escapes all special characters correctly before assembling the payload.
notify() {
  local event="$1"
  local message="$2"
  local title="${3:-$INSTANCE_NAME}"
  local color="${4:-}"

  # Skip if no webhook URL configured
  if [[ -z "${WEBHOOK_URL:-}" || "${WEBHOOK_URL:-}" == "none" ]]; then
    return 0
  fi

  # Skip if this event type is not enabled
  if ! _event_enabled "$event"; then
    return 0
  fi

  # Without a color from the caller, the event name picks one
  if [[ -z "$color" ]]; then
    case "$event" in
      *_failed|*_error)   color=15158332 ;; # Red
      *_warning)          color=16776960 ;; # Yellow
      *_complete|*_start) color=3066993  ;; # Green
      *)                  color=3447003  ;; # Blue
    esac
  fi

  local timestamp
  timestamp=$(date -u +"%Y-%m-%dT%H:%M:%SZ")

  # Require jq for safe JSON construction — abort silently if unavailable
  if ! command -v jq &>/dev/null; then
    warn "[webhook] jq not found: notification skipped. Install jq to enable webhooks."
    return 0
  fi

  local payload
  # Detect if it's a Discord webhook
  if [[ "$WEBHOOK_URL" == *"discord.com/api/webhooks"* || "$WEBHOOK_URL" == *"discordapp.com/api/webhooks"* ]]; then
    # Discord embed format — all string values escaped by jq via --arg
    payload=$(jq -nc \
      --arg     title  "$title"     \
      --arg     desc   "$message"   \
      --argjson color  "$color"     \
      --arg     ts     "$timestamp" \
      --arg     footer "$event"     \
      '{embeds:[{title:$title,description:$desc,color:$color,timestamp:$ts,footer:{text:$footer}}]}')
  else
    # Generic webhook JSON
    payload=$(jq -nc \
      --arg     event    "$event"         \
      --arg     instance "$INSTANCE_NAME" \
      --arg     title    "$title"         \
      --arg     message  "$message"       \
      --arg     ts       "$timestamp"     \
      '{event:$event,instance:$instance,title:$title,message:$message,timestamp:$ts}')
  fi

  # Abort if jq produced empty output (should not happen, but be defensive)
  if [[ -z "$payload" ]]; then
    warn "[webhook] Failed to build JSON payload: notification skipped."
    return 0
  fi

  # Send async (don't block the caller). The URL is a secret (Discord webhook
  # tokens live in the path), so it goes to curl as a config line on stdin and
  # never appears in the process list. --max-time bounds how long a dead
  # endpoint can hold the request, -f turns an HTTP error into a non-zero exit.
  # Callers that are about to exit should run wait_for_notifications first.
  local url_escaped=${WEBHOOK_URL//\\/\\\\}
  url_escaped=${url_escaped//\"/\\\"}
  # The lock descriptors (7, 8, 9) are closed for curl, or a request still in
  # flight after the script exits would keep the flock for up to --max-time.
  printf 'url = "%s"\n' "$url_escaped" | curl -sS -f -o /dev/null -X POST \
    --connect-timeout 5 --max-time 10 \
    -H "Content-Type: application/json" \
    -d "$payload" \
    --config - 2> /dev/null 7>&- 8>&- 9>&- &
  _WEBHOOK_PIDS+=("$!")
}

_WEBHOOK_PIDS=()

# Wait for in-flight notifications (each is bounded by curl's --max-time).
# Always returns 0 so a dead endpoint never fails a caller; with --status it
# returns 1 when any request failed (used by doctor.sh --test-webhook).
wait_for_notifications() {
  local pid rc=0
  for pid in "${_WEBHOOK_PIDS[@]}"; do
    wait "$pid" 2> /dev/null || rc=1
  done
  _WEBHOOK_PIDS=()
  [[ "${1:-}" == "--status" ]] && return "$rc"
  return 0
}

# Convenience wrappers
notify_success() { notify "$1" "$2" "${3:-$INSTANCE_NAME}" 3066993; }
notify_error()   { notify "$1" "$2" "${3:-$INSTANCE_NAME}" 15158332; }
notify_warning() { notify "$1" "$2" "${3:-$INSTANCE_NAME}" 16776960; }
