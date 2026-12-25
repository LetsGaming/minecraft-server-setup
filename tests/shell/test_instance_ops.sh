#!/bin/bash
# Tests for common/instance_ops.sh, the building blocks of the upgrade job.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/lib/assert.sh"
source "$HERE/lib/fixture.sh"

setup() { make_fixture; trap cleanup_fixture EXIT; }
OPS="common/instance_ops.sh"

test_running_reports_the_server_state() {
  setup
  run_script "$OPS" running
  assert_rc 1 "$RC" "down when nothing runs"
  server_running
  run_script "$OPS" running
  assert_rc 0 "$RC" "up when the session exists"
}

test_stop_stops_the_service_and_confirms_it_is_down() {
  setup
  server_running
  run_script "$OPS" stop
  assert_rc 0 "$RC" "stop succeeds"
  assert_logged "systemctl stop testinst.service" "through systemctl"
  run_script "$OPS" running
  assert_rc 1 "$RC" "and the server is down afterwards"
}

test_stop_fails_when_the_service_will_not_stop() {
  setup
  server_running
  export SYSTEMCTL_STOP_RC=1
  run_script "$OPS" stop
  assert_nonzero "$RC" "a failed stop is a failure"
}

test_halt_does_not_try_to_save() {
  setup
  server_running
  run_script "$OPS" halt
  assert_rc 0 "$RC" "halt succeeds"
  assert_not_logged "save-all" "no save is attempted on a broken server"
}

test_start_starts_the_service() {
  setup
  run_script "$OPS" start
  assert_rc 0 "$RC" "start succeeds"
  assert_logged "systemctl start testinst.service" "through systemctl"
}

test_unknown_command_is_a_usage_error() {
  setup
  run_script "$OPS" frobnicate
  assert_rc 64 "$RC" "usage error"
}

# ── maintenance.sh and the operation lock ────────────────────────────────────

# Starts maintenance mode in the background and returns once it is waiting.
start_maintenance() {
  # The script waits in a loop around sleep, so sleep must really pause.
  printf '#!/bin/bash\nexec /bin/sleep 0.1\n' > "$T/bin/sleep"
  export SCREEN_SHIM_SAVE_LOG="$T/server/logs/latest.log"
  server_running
  ( cd "$T/scripts" && exec bash maintenance.sh --admin boss > "$T/maintenance.out" 2>&1 < /dev/null ) &
  MAINTENANCE_PID=$!
  wait_until grep -qs "Maintenance mode active" "$T/scripts/logs/maintenance.log"
}

stop_maintenance() {
  kill "$MAINTENANCE_PID" 2>/dev/null
  wait "$MAINTENANCE_PID" 2>/dev/null
  pkill -f "$T/server/logs/latest.log" 2>/dev/null
  return 0
}

wait_until() {
  local i
  for ((i = 0; i < 300; i++)); do
    "$@" && return 0
    /bin/sleep 0.1
  done
  return 1
}

restarts() { grep -c '^systemctl restart' "$SHIM_LOG"; }

take_operation_lock() {
  ( cd "$T/scripts" && source common/server_control.sh && source common/utils.sh && acquire_operation_lock backup )
}

test_maintenance_leaves_the_operation_lock_free_while_it_waits() {
  setup
  start_maintenance
  assert_eq 1 "$(restarts)" "restarted into maintenance"
  OUT="$(take_operation_lock 2>&1)"; RC=$?
  assert_rc 0 "$RC" "a backup can run during the maintenance window"
  stop_maintenance
  assert_eq 2 "$(restarts)" "restarted again on the way out"
  assert_eq current "$(cat "$T/server/server.properties")" "server.properties is as before"
}

test_leaving_maintenance_waits_for_a_running_operation() {
  setup
  start_maintenance
  ( cd "$T/scripts" && source common/server_control.sh && source common/utils.sh &&
    acquire_operation_lock backup && touch "$T/state/held" &&
    wait_until test -e "$T/state/let_go" ) > /dev/null 2>&1 &
  local holder=$!
  wait_until test -e "$T/state/held"
  assert_exists "$T/state/held" "another operation holds the lock"
  kill "$MAINTENANCE_PID"
  wait_until grep -qs "Waiting for it to finish" "$T/maintenance.out"
  assert_contains "$(cat "$T/maintenance.out")" "Waiting for it to finish" "says it is waiting"
  assert_eq 1 "$(restarts)" "no restart while the other operation runs"
  touch "$T/state/let_go"
  wait "$holder"
  wait "$MAINTENANCE_PID" 2>/dev/null
  pkill -f "$T/server/logs/latest.log" 2>/dev/null
  assert_eq 2 "$(restarts)" "restarted once the lock was free"
}

test_maintenance_does_not_start_while_an_operation_runs() {
  setup
  ( cd "$T/scripts" && source common/server_control.sh && source common/utils.sh &&
    set +e; acquire_operation_lock backup && unset MC_OPERATION_LOCK_HELD &&
    { run_script maintenance.sh --admin boss; echo "$RC" > "$T/state/rc"; } ) > /dev/null 2>&1
  assert_file_content "$T/state/rc" 75 "busy"
  assert_not_logged "systemctl restart" "nothing was restarted"
}

run_tests
