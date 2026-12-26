#!/bin/bash
# create_service.sh must not write over a systemd unit that is not this suite's.
# sudo only reaches tee and chmod inside the scratch tree; systemctl is a shim.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/lib/assert.sh"
source "$HERE/lib/fixture.sh"

SCRIPT="$(cd "$HERE/../.." && pwd)/src/setup/management/create_service.sh"

setup() {
  make_fixture; trap cleanup_fixture EXIT
  export MAIN_DIR="$T" TARGET_DIR_NAME="mc-root" INSTANCE_NAME="cron" USER="tester" SYSTEMD_UNIT_DIR="$T/units"
  mkdir -p "$T/units"
  cat > "$T/bin/sudo" <<'SH'
#!/bin/bash
echo "sudo $*" >> "$SHIM_LOG"
case "$1" in tee | chmod) exec "$@" ;; esac
exit 0
SH
  chmod +x "$T/bin/sudo"
}

create_service() { # sets OUT and RC
  RC=0
  OUT="$(bash "$SCRIPT" 2>&1 < /dev/null)" || RC=$?
}

test_a_name_the_system_already_uses_is_refused_before_anything_is_written() {
  setup
  export SYSTEMCTL_SHIM_UNITS="cron.service"
  create_service
  assert_nonzero "$RC" "the step fails"
  assert_contains "$OUT" "'cron' is taken" "the name is named"
  assert_contains "$OUT" "another INSTANCE_NAME" "the message says what to do"
  assert_missing "$T/units/cron.service" "no unit is written"
  assert_not_logged "sudo " "nothing was run as root"
}

test_a_unit_someone_else_wrote_is_left_alone() {
  setup
  printf '[Service]\nExecStart=/usr/sbin/cron -f\n' > "$T/units/cron.service"
  local before
  before="$(cat "$T/units/cron.service")"
  create_service
  assert_nonzero "$RC" "the step fails"
  assert_contains "$OUT" "'cron' is taken" "the name is named"
  assert_file_content "$T/units/cron.service" "$before" "the unit is unchanged"
}

test_a_free_name_is_written_and_a_re_run_is_accepted() {
  setup
  export INSTANCE_NAME="survival"
  create_service
  assert_rc 0 "$RC" "the first run writes the unit"
  export SYSTEMCTL_SHIM_UNITS="survival.service"
  create_service
  assert_rc 0 "$RC" "the suite's own unit is not a conflict"
  assert_exists "$T/units/survival.service" "the unit is there"
}

test_an_older_unit_of_this_suite_is_accepted() {
  setup
  export INSTANCE_NAME="survival" SYSTEMCTL_SHIM_UNITS="survival.service"
  printf '[Service]\nExecStart=/usr/bin/screen -DmS survival /usr/bin/bash /home/x/mc/survival/start.sh\n' > "$T/units/survival.service"
  create_service
  assert_rc 0 "$RC" "a unit without ExecStop is still recognised"
}

run_tests
