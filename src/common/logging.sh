#!/bin/bash
set -e

# shellcheck source=src/scripts/common/out.sh
source "$(dirname "${BASH_SOURCE[0]}")/../scripts/common/out.sh"
log() { info "$1"; }

run_or_echo() {
  if [ "$DRY_RUN" = true ]; then
    echo "[DRY-RUN] $1"
  else
    eval "$1"
  fi
}

vlog() {
  if [ "$VERBOSE" = true ]; then
    log "$1"
  fi
}
