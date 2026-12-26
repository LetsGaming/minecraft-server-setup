#!/bin/bash
# The error handling rule (CONTRIBUTING.md): an entry script sets
# -euo pipefail, a sourced library sets no shell options. Every shell file is
# one or the other; a file that does not follow the rule is listed here with
# the options it has and why.
# shellcheck source=lib/assert.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/assert.sh"

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

LIBRARIES="
migrate-lib/*.sh
src/common/*.sh
src/wizard/*.sh
src/mirror/lib/*.sh
src/scripts/backup/lib/*.sh
src/scripts/common/archive_restore.sh
src/scripts/common/load_variables.sh
src/scripts/common/out.sh
src/scripts/common/server_control.sh
src/scripts/common/utils.sh
src/scripts/common/validate.sh
src/scripts/common/webhook.sh
src/setup/management/cron_lib.sh
src/setup/management/timer_lib.sh
"

# path|the file's top-level set lines, joined with "; "|reason
EXCEPTIONS="
main.sh|set -e|-u and pipefail are not tested across every wizard route and library it sources
src/scripts/backup/backup.sh|set -e; set -o errtrace|live backups; -u and pipefail are not tested on every path of the libraries it sources
src/scripts/backup/automation/cleanup_backups.sh|set -e|deletes backups; -u and pipefail are not tested on every retention path
src/scripts/backup/automation/run_backup.sh|set -e|scheduled backups; -u and pipefail are not tested on every path
src/scripts/backup/automation/scheduled_restart.sh|set -e|no test runs it
src/scripts/common/graceful_stop.sh|set +e|the unit's ExecStop must always exit 0
src/scripts/maintenance.sh|set -e|runs on the live server; -u and pipefail are not tested on its traps and join monitor
src/scripts/manage.sh|set -e|tests run only some of its commands
src/scripts/message_onjoin.sh|set -e|long-running log monitor; -u and pipefail are not tested on every event
src/scripts/restart.sh|set -e|restarts the live server; -u and pipefail are not tested on every path of the libraries it sources
src/scripts/shutdown.sh|set -e|stops the live server; -u and pipefail are not tested on every path of the libraries it sources
src/scripts/smart_restart.sh|set -e|restarts the live server; -u and pipefail are not tested on every path of the libraries it sources
src/scripts/start.sh|set -e|starts the live server; -u and pipefail are not tested on every path of the libraries it sources
src/scripts/misc/doctor.sh|set -u; set +e|every check runs, also after one fails
src/scripts/misc/load_chunks.sh|set -e|long-running log monitor; -u and pipefail are not tested on every event
src/scripts/misc/status.sh|set -e|its pipelines over server output are not tested under pipefail
src/scripts/misc/xaero_config.sh|set -u|handles each failure itself so that one bad file does not stop the others
src/setup/management/agree_eula.sh|set -e|no test runs it
src/setup/structure/copy_scripts.sh|set -e|no test runs it
src/vanilla/start.sh|set -o pipefail|must survive a failing Java run to restart it
src/vanilla/structure/move_files.sh|set -e|no test runs it
"

# The libraries that still set -e, and why: a caller does not set it itself.
LIBRARY_EXCEPTIONS="
src/scripts/common/load_variables.sh|set -e|world/prune-chunks.js and graceful_stop.sh source it without setting -e
src/scripts/common/server_control.sh|set -e|graceful_stop.sh sources it without setting -e
src/scripts/common/utils.sh|set -e|world/prune-chunks.js sources it without setting -e
"

shell_files() {
  (cd "$REPO" && find main.sh migrate.sh mirror.sh migrate-lib src -name '*.sh' -not -path '*/node_modules/*' | LC_ALL=C sort)
}

is_library() { # path
  local pattern
  while IFS= read -r pattern; do
    # shellcheck disable=SC2053  # the list holds patterns
    [[ -n "$pattern" && "$1" == $pattern ]] && return 0
  done <<< "$LIBRARIES"
  return 1
}

# The unindented set lines: what holds for the whole file.
options_of() { # path
  { grep -E '^set [-+]' "$REPO/$1" || true; } | tr -d '\r' | paste -sd ';' - | sed 's/;/; /g'
}

listed() { # list path -> the options the list records, or nothing
  awk -F'|' -v p="$2" '$1 == p {print $2}' <<< "$1"
}

test_entry_scripts_set_euo_pipefail_or_are_listed() {
  local f actual expected wrong=""
  while IFS= read -r f; do
    is_library "$f" && continue
    actual="$(options_of "$f")"
    expected="$(listed "$EXCEPTIONS" "$f")"
    if [[ -n "$expected" ]]; then
      [[ "$actual" == "$expected" ]] || wrong+="$f: listed with '$expected', has '$actual'"$'\n'
    elif [[ ! "$actual" =~ ^set\ -E?euo\ pipefail$ ]]; then
      wrong+="$f: has '$actual'"$'\n'
    fi
  done < <(shell_files)
  assert_eq "" "$wrong" "entry scripts follow the rule"
}

test_libraries_set_no_shell_options_or_are_listed() {
  local f actual expected wrong=""
  while IFS= read -r f; do
    is_library "$f" || continue
    actual="$(options_of "$f")"
    expected="$(listed "$LIBRARY_EXCEPTIONS" "$f")"
    [[ "$actual" == "$expected" ]] || wrong+="$f: expected '$expected', has '$actual'"$'\n'
  done < <(shell_files)
  assert_eq "" "$wrong" "libraries follow the rule"
}

test_every_listed_file_exists() {
  local f rest missing=""
  while IFS='|' read -r f rest; do
    [[ -z "$f" || -f "$REPO/$f" ]] || missing+="$f"$'\n'
  done <<< "$EXCEPTIONS$LIBRARY_EXCEPTIONS"
  assert_eq "" "$missing" "no stale entry"
}

run_tests
