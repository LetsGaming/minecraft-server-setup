#!/bin/bash
set -e

# shellcheck source=src/scripts/common/out.sh
source "$(dirname "${BASH_SOURCE[0]}")/../scripts/common/out.sh"
ui_is_interactive() {
  [ "${MC_SETUP_FORCE_TTY:-}" = 1 ] && return 0
  [ -t 0 ] && [ -t 1 ]
}

ui_color_enabled() {
  [ -z "${NO_COLOR:-}" ] || return 1
  [ "${TERM:-dumb}" != dumb ] || return 1
  [ "${MC_SETUP_FORCE_TTY:-}" = 1 ] && return 0
  [ -t 1 ]
}

ui_notice() { # severity message
  local severity="$1" message="$2"
  case "$severity" in
    adjusted) warn "ADJUSTED: $message" ;;
    warning) warn "$message" ;;
    error) error "$message" ;;
    info) info "$message" ;;
    *) error "ui_notice: unknown severity '$severity'"; return 1 ;;
  esac
}
