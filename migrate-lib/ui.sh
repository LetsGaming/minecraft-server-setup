#!/bin/bash
# Terminal colors, message helpers and the dry-run command wrapper.
# Sourced by migrate.sh: functions and constants only, nothing runs when it is loaded.

# ── Colors ──
# The rule of src/common/ui.sh, copied: migrate.sh runs from a copy without src/common.
migrate_color_enabled() {
  [[ -z "${NO_COLOR:-}" ]] || return 1
  [[ "${TERM:-dumb}" != dumb ]] || return 1
  [[ "${MC_SETUP_FORCE_TTY:-}" != 1 ]] || return 0
  [[ -t "${1:-1}" ]]
}

if migrate_color_enabled; then
  GREEN='\033[0;32m'; YELLOW='\033[0;33m'; RED='\033[0;31m'; BOLD='\033[1m'; NC='\033[0m'
else
  GREEN=''; YELLOW=''; RED=''; BOLD=''; NC=''
fi

# The format of src/scripts/common/out.sh, copied for the same reason.
_migrate_tag() { # fd colour level text...
  local fd="$1" color="$2" level="$3"
  shift 3
  if [[ -n "$color" ]] && migrate_color_enabled "$fd"; then
    echo -e "${color}[$level]\033[0m $*" >&"$fd"
  else
    echo -e "[$level] $*" >&"$fd"
  fi
}
log()  { _migrate_tag 1 '\033[0;32m' OK "$@"; }
note() { _migrate_tag 1 "" INFO "$@"; }
warn() { _migrate_tag 2 '\033[0;33m' WARN "$@"; }
err()  { _migrate_tag 2 '\033[0;31m' ERROR "$@"; }
info() { echo -e "    $*"; }

# Defined here (not further down) so the helpers below can use it.
run_cmd() {
  $DRY_RUN && echo "[DRY-RUN] $*" || "$@"
}
