#!/bin/bash
# Status output in one format: "[LEVEL] text". Warnings and errors go to stderr.
# Sourced; defines functions only, so it is safe to source more than once.

# out_color_enabled <fd>: the rule of ui_color_enabled, for the stream written to.
out_color_enabled() {
  [[ -z "${NO_COLOR:-}" ]] || return 1
  [[ "${TERM:-dumb}" != dumb ]] || return 1
  [[ "${MC_SETUP_FORCE_TTY:-}" != 1 ]] || return 0
  [[ -t "$1" ]]
}

# _out_tag <fd> <level> <colour code|""> <text...>
_out_tag() {
  local fd="$1" level="$2" color="$3"
  shift 3
  if [[ -n "$color" ]] && out_color_enabled "$fd"; then
    printf '\033[%sm[%s]\033[0m %s\n' "$color" "$level" "$*" >&"$fd"
  else
    printf '[%s] %s\n' "$level" "$*" >&"$fd"
  fi
}

info() { _out_tag 1 INFO "" "$@"; }
ok() { _out_tag 1 OK 32 "$@"; }
warn() { _out_tag 2 WARN 33 "$@"; }
error() { _out_tag 2 ERROR 31 "$@"; }

# out_line <level> <line>: a line that is already formatted (timestamped logs),
# written to the stream of its level.
out_line() {
  if [[ "$1" == WARN || "$1" == ERROR ]]; then
    printf '%s\n' "$2" >&2
  else
    printf '%s\n' "$2"
  fi
}
