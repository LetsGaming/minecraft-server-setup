#!/bin/bash
# Tests for acquire_operation_lock in common/utils.sh.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/lib/assert.sh"
source "$HERE/lib/fixture.sh"

setup() {
  make_fixture; trap cleanup_fixture EXIT
  export INSTANCE_LOCK_DIR="$T/locks"
  unset MC_OPERATION_LOCK_HELD
}

try_lock() { # kind -> sets RC, OUT
  OUT="$( cd "$T/scripts" && source common/utils.sh && acquire_operation_lock "$1" && echo "held=${MC_OPERATION_LOCK_HELD:-}" )" 2>&1
  RC=$?
}

test_free_slot_is_taken_and_exported() {
  setup
  try_lock upgrade
  assert_rc 0 "$RC" "acquired when nobody holds it"
  assert_contains "$OUT" "held=1" "children are told the lock is held"
  assert_file_content "$T/locks/operation_testinst.lock.kind" "upgrade" "the holder's kind is recorded"
}

test_busy_slot_names_the_running_operation() {
  setup
  mkdir -p "$T/locks"
  echo "restore" > "$T/locks/operation_testinst.lock.kind"
  export FLOCK_SHIM_BUSY=1
  try_lock upgrade
  assert_rc 1 "$RC" "refused while another operation runs"
  assert_contains "$OUT" "Another operation (restore)" "says which one"
}

test_a_child_of_the_holder_passes() {
  setup
  export FLOCK_SHIM_BUSY=1 MC_OPERATION_LOCK_HELD=1
  try_lock backup
  assert_rc 0 "$RC" "scripts the holder starts do not wait on it"
}

try_mkdir_lock() { # kind -> sets RC, OUT; forces the mkdir fallback
  OUT="$( cd "$T/scripts" && source common/utils.sh && _have_flock() { return 1; } && acquire_operation_lock "$1" && echo "held=${MC_OPERATION_LOCK_HELD:-}" )" 2>&1
  RC=$?
}

test_mkdir_lock_is_not_taken_over_before_its_pid_is_written() {
  setup
  mkdir -p "$T/locks/operation_testinst.lock.d"
  try_mkdir_lock upgrade
  assert_rc 1 "$RC" "a fresh lock with no pid yet is busy, not abandoned (S-030)"
  touch -d "5 minutes ago" "$T/locks/operation_testinst.lock.d"
  try_mkdir_lock upgrade
  assert_rc 0 "$RC" "an old one without a pid is abandoned and taken over"
}

test_mkdir_lock_of_a_dead_holder_is_taken_over() {
  setup
  mkdir -p "$T/locks/operation_testinst.lock.d"
  echo 999999 > "$T/locks/operation_testinst.lock.d/pid"
  try_mkdir_lock upgrade
  assert_rc 0 "$RC" "the holder is gone"
}

# The server update against a lock somebody else holds. No request is answered,
# so a run that gets past the lock fails on its first download instead.
run_server_update() { # args... -> sets RC, OUT
  cp -r "$SCRIPTS_SRC/update" "$T/scripts/"
  echo '{"gameVersion":"1.21.1","modLoader":"vanilla","mods":{}}' > "$T/scripts/common/downloaded_versions.json"
  echo '{}' > "$T/stub.json"
  OUT="$(cd "$T/scripts" && NODE_OPTIONS="--require $SHELL_TEST_DIR/../js/axiosStub.cjs" AXIOS_STUB_FILE="$T/stub.json" \
    MC_TEST_NO_FLOCK=1 MC_TEST_LOCK_WAIT=1 node update/update-server.js "$@" 2>&1 < /dev/null)"
  RC=$?
}

hold_the_lock() {
  mkdir -p "$T/locks/operation_testinst.lock.d"
  echo "$$" > "$T/locks/operation_testinst.lock.d/pid"
  echo "restore" > "$T/locks/operation_testinst.lock.kind"
}

test_a_server_update_does_not_run_beside_another_operation() {
  setup
  hold_the_lock
  run_server_update 1.21.5 --apply --json
  assert_rc 75 "$RC" "--apply is refused"
  assert_contains "$OUT" "Another operation (restore)" "says which one"
  run_server_update 1.21.5 --yes
  assert_rc 75 "$RC" "the interactive update is refused"
}

test_a_server_update_started_by_the_holder_runs() {
  setup
  hold_the_lock
  export MC_OPERATION_LOCK_HELD=1
  run_server_update 1.21.5 --apply --json
  assert_rc 1 "$RC" "it gets past the lock and fails on the unanswered download"
  assert_contains "$OUT" "no canned response" "it went on to the version list"
}

run_tests
