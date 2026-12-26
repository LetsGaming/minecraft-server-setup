#!/bin/bash
# The output helper: format, stream and colour rule, and that no script brings
# its own prefix-printing function.
# shellcheck source=lib/assert.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/assert.sh"

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
OUT_SH="$REPO/src/scripts/common/out.sh"

# on <1|2> <command...>: what the helper call writes to that stream only.
on() {
  local fd="$1"
  shift
  if [[ "$fd" == 1 ]]; then
    NO_COLOR=1 bash -c 'source "$0"; "$@"' "$OUT_SH" "$@" 2> /dev/null
  else
    # shellcheck disable=SC2069  # stderr into the pipe, stdout dropped
    NO_COLOR=1 bash -c 'source "$0"; "$@"' "$OUT_SH" "$@" 2>&1 > /dev/null
  fi
}

test_each_level_has_its_format_and_stream() {
  assert_eq "[INFO] a  b" "$(on 1 info "a  b")" "info on stdout"
  assert_eq "[OK] ready" "$(on 1 ok ready)" "ok on stdout"
  assert_eq "[WARN] careful" "$(on 2 warn careful)" "warn on stderr"
  assert_eq '[ERROR] %s \n broke' "$(on 2 error '%s \n broke')" "the text is not a format string"
  assert_eq "" "$(on 1 warn careful)" "no warning on stdout"
  assert_eq "" "$(on 1 error broke)" "no error on stdout"
  assert_eq "" "$(on 2 info fine)" "no info on stderr"
}

test_timestamped_lines_keep_their_text_and_split_by_level() {
  assert_eq "t [INFO] x" "$(on 1 out_line INFO "t [INFO] x")" "info line on stdout"
  assert_eq "t [WARN] x" "$(on 2 out_line WARN "t [WARN] x")" "warn line on stderr"
  assert_eq "" "$(on 1 out_line ERROR "t [ERROR] x")" "no error line on stdout"
}

colour_of() { # env arguments...
  env "$@" bash -c 'source "$0"; error x' "$OUT_SH" 2>&1
}

test_colour_only_for_a_terminal_without_no_color_and_dumb() {
  assert_eq $'\033[31m[ERROR]\033[0m x' "$(colour_of -u NO_COLOR TERM=xterm MC_SETUP_FORCE_TTY=1)" "colour on a terminal"
  assert_eq "[ERROR] x" "$(colour_of -u NO_COLOR -u MC_SETUP_FORCE_TTY TERM=xterm)" "no colour into a pipe"
  assert_eq "[ERROR] x" "$(colour_of NO_COLOR=1 TERM=xterm MC_SETUP_FORCE_TTY=1)" "NO_COLOR wins"
  assert_eq "[ERROR] x" "$(colour_of -u NO_COLOR TERM=dumb MC_SETUP_FORCE_TTY=1)" "a dumb terminal gets none"
}

# file:function pairs that print a level prefix themselves, and why:
#   out.sh               the helper
#   migrate-lib          runs from a copy without src/
#   root_helper.sh       installed alone under /usr/local/lib
#   vanilla/start.sh     copied into the instance folder alone
#   doctor, mirror test  report lines on stdout that doctor.sh parses
#   timer_lib, cron_lib  write the prefix inline: migrate.sh sources timer_lib,
#                        and its info() is not the one of out.sh
ALLOWED="
migrate-lib/server_migrations.sh:_sm_say
migrate-lib/ui.sh:_migrate_tag
mirror.sh:bad
mirror.sh:ok
mirror.sh:report
src/mirror/root_helper.sh:fail
src/mirror/root_helper.sh:say
src/scripts/common/out.sh:_out_tag
src/scripts/misc/doctor.sh:report
src/setup/management/cron_lib.sh:read_crontab
src/setup/management/timer_lib.sh:timer_install
src/setup/management/timer_lib.sh:timer_quote
src/vanilla/start.sh:error
"

# Every shell function whose body writes a line that starts with a level tag.
prefix_printers() {
  local f
  (cd "$REPO" && find main.sh migrate.sh mirror.sh migrate-lib src -name '*.sh' -not -path '*/node_modules/*' | sort) | while IFS= read -r f; do
    awk -v file="$f" '
      function check(text) {
        if (name != "" && text ~ /(echo|printf)( +-[a-z]+)* +["\047](\$\{[A-Za-z_]+\})?(\\033\[%sm)?\[(INFO|WARN|WARNING|ERROR|OK|FAIL|%s|\$level|\$1|✓|✗|⚠)\](\\033\[0m)? /) print file ":" name
      }
      /^[ \t]*[A-Za-z_][A-Za-z_0-9]*\(\)[ \t]*\{/ {
        name = $0; sub(/^[ \t]*/, "", name); sub(/\(.*/, "", name)
        match($0, /^[ \t]*/); indent = substr($0, 1, RLENGTH)
        rest = $0; sub(/^[^{]*\{/, "", rest)
        check(rest)
        if (rest ~ /\}[ \t]*(#.*)?$/) name = ""
        next
      }
      name != "" && $0 == indent "}" { name = ""; next }
      { check($0) }
    ' "$REPO/$f"
  done | LC_ALL=C sort -u
}

test_no_script_brings_its_own_prefix_function() {
  local found extra
  found="$(prefix_printers)"
  extra="$(LC_ALL=C comm -23 <(printf '%s\n' "$found") <(printf '%s\n' "$ALLOWED" | sed '/^$/d' | LC_ALL=C sort))"
  assert_eq "" "$extra" "only the listed functions print a level prefix"
  assert_contains "$found" "src/scripts/common/out.sh:_out_tag" "the check sees the helper"
  assert_contains "$found" "src/mirror/root_helper.sh:fail" "the check sees a one-line function"
}

run_tests
