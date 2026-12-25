#!/bin/bash
# Tests for rollback.sh.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/lib/assert.sh"
source "$HERE/lib/fixture.sh"

# Once the server has been started again, it logs "Done" while the script waits.
setup() {
  make_fixture
  trap cleanup_fixture EXIT
  cat > "$T/bin/sleep" <<SH
#!/bin/bash
grep -q '^systemctl start' "$SHIM_LOG" && echo '[00:00:09] [Server thread/INFO]: Done (1.0s)! For help, type "help"' >> "$T/server/logs/latest.log"
exit 0
SH
}
ROLLBACK="rollback.sh"
UPDATE_DIR_REL="archives/update"

test_rollback_restores_latest_update_backup() {
  setup
  make_archive "$T/backups/$UPDATE_DIR_REL/minecraft_backup_2026-01-01_00-00-00.tar.zst" before-update
  server_running
  run_script "$ROLLBACK" --y
  assert_rc 0 "$RC" "rollback exits 0"
  assert_file_content "$T/server/world/level.dat" before-update "world restored"
  assert_logged "systemctl stop testinst.service" "server stopped through systemctl"
  assert_logged "systemctl start testinst.service" "server started again"
}

test_the_metadata_folder_does_not_stay_in_the_live_server() {
  setup
  make_archive_with_unit "$T/backups/$UPDATE_DIR_REL/minecraft_backup_m.tar.zst" before-update testinst.service "ExecStart=/bin/true"
  server_running
  run_script "$ROLLBACK" --y
  assert_rc 0 "$RC" "rollback exits 0"
  assert_file_content "$T/server/world/level.dat" before-update "world restored"
  assert_missing "$T/server/.mc-meta" "the archived copy of variables and units is removed"
}

test_no_update_backups() {
  setup
  run_script "$ROLLBACK" --y
  assert_rc 1 "$RC" "missing update directory exits 1"
  assert_file_content "$T/server/world/level.dat" current "server untouched"
}

test_list_flag() {
  setup
  make_archive "$T/backups/$UPDATE_DIR_REL/minecraft_backup_2026-01-01_00-00-00.tar.zst" x
  run_script "$ROLLBACK" --list
  assert_rc 0 "$RC" "--list exits 0"
  assert_contains "$OUT" "minecraft_backup_2026-01-01_00-00-00.tar.zst" "lists the archive"
}

test_failed_stop_aborts_and_keeps_world() {
  setup
  make_archive "$T/backups/$UPDATE_DIR_REL/minecraft_backup_a.tar.zst" before-update
  server_running
  export SYSTEMCTL_STOP_RC=1
  run_script "$ROLLBACK" --y
  assert_nonzero "$RC" "rollback aborts when systemctl stop fails"
  assert_not_contains "$OUT" "Restoring backup" "never reaches the restore step"
  assert_file_content "$T/server/world/level.dat" current "world untouched"
  assert_exists "$T/server/.live_dotfile" "dotfiles untouched"
}

test_server_still_running_after_stop_aborts() {
  setup
  make_archive "$T/backups/$UPDATE_DIR_REL/minecraft_backup_a.tar.zst" before-update
  server_running
  # stop reports success but the session never goes away
  cat > "$T/bin/systemctl" <<'SH'
#!/bin/bash
echo "systemctl $*" >> "$SHIM_LOG"
exit 0
SH
  run_script "$ROLLBACK" --y
  assert_nonzero "$RC" "rollback aborts"
  assert_contains "$OUT" "is running" "says why"
  assert_file_content "$T/server/world/level.dat" current "world untouched"
}

test_rollback_unpacks_the_archive_before_stopping_the_server() {
  setup
  make_archive "$T/backups/$UPDATE_DIR_REL/minecraft_backup_a.tar.zst" before-update
  server_running
  run_script "$ROLLBACK" --y
  assert_rc 0 "$RC" "rollback exits 0"
  local extract_line stop_line
  extract_line="$(grep -n '^tar -x' "$SHIM_LOG" | head -n1 | cut -d: -f1)"
  stop_line="$(grep -n '^systemctl stop' "$SHIM_LOG" | head -n1 | cut -d: -f1)"
  assert_eq 1 "$([[ -n "$extract_line" && -n "$stop_line" && "$extract_line" -lt "$stop_line" ]] && echo 1 || echo 0)" "extraction happens while the server still runs"
}

test_corrupt_archive_aborts_before_stopping_server() {
  setup
  mkdir -p "$T/backups/$UPDATE_DIR_REL"
  echo "garbage" > "$T/backups/$UPDATE_DIR_REL/minecraft_backup_bad.tar.zst"
  server_running
  run_script "$ROLLBACK" --y
  assert_nonzero "$RC" "corrupt archive fails"
  assert_not_logged "systemctl stop" "server never stopped"
  assert_file_content "$T/server/world/level.dat" current "world untouched"
}

test_extraction_failure_keeps_world_and_never_stops_the_server() {
  setup
  make_archive "$T/backups/$UPDATE_DIR_REL/minecraft_backup_a.tar.zst" before-update
  server_running
  export TAR_SHIM_FAIL_EXTRACT=1
  run_script "$ROLLBACK" --y
  assert_nonzero "$RC" "rollback fails"
  assert_file_content "$T/server/world/level.dat" current "world untouched"
  assert_exists "$T/server/.live_dotfile" "dotfiles untouched"
  assert_not_logged "systemctl stop" "the server was never stopped"
  assert_contains "$OUT" "was not stopped" "says so"
  assert_eq "" "$(find "$T" -maxdepth 1 -name 'server.*')" "staging directory cleaned up"
}

test_a_swap_failure_starts_the_server_again() {
  setup
  make_archive "$T/backups/$UPDATE_DIR_REL/minecraft_backup_a.tar.zst" before-update
  server_running
  # mv shim: refuse to move the server directory aside.
  cat > "$T/bin/mv" <<SH
#!/bin/bash
for a in "\$@"; do [[ "\$a" == "$T/server" ]] && { echo "mv: cannot move" >&2; exit 1; }; done
exec "$(PATH="${PATH#"$T/bin:"}" command -v mv)" "\$@"
SH
  chmod +x "$T/bin/mv"
  run_script "$ROLLBACK" --y
  assert_nonzero "$RC" "rollback fails"
  assert_file_content "$T/server/world/level.dat" current "world untouched"
  assert_logged "systemctl start testinst.service" "server started again"
}

test_rollback_replaces_dotfiles() {
  setup
  make_archive "$T/backups/$UPDATE_DIR_REL/minecraft_backup_a.tar.zst" before-update
  run_script "$ROLLBACK" --y
  assert_rc 0 "$RC" "rollback exits 0"
  assert_missing "$T/server/.live_dotfile" "stale dotfile gone"
  assert_exists "$T/server/.restored_dotfile" "archive dotfile present"
}

test_keep_old_keeps_the_replaced_server_files() {
  setup
  make_archive "$T/backups/$UPDATE_DIR_REL/minecraft_backup_a.tar.zst" before-update
  server_running
  run_script "$ROLLBACK" --y --keep-old
  assert_rc 0 "$RC" "rollback exits 0"
  assert_file_content "$T/server/world/level.dat" before-update "world restored"
  assert_file_content "$T/server.pre-restore/world/level.dat" current "the previous world is kept"
}

test_rollback_keeps_the_replaced_files_by_default() {
  setup
  make_archive "$T/backups/$UPDATE_DIR_REL/minecraft_backup_a.tar.zst" before-update
  server_running
  run_script "$ROLLBACK" --y
  assert_rc 0 "$RC" "rollback exits 0"
  assert_file_content "$T/server.pre-restore/world/level.dat" current "the previous world is kept"
}

test_rollback_discard_old_deletes_the_replaced_files() {
  setup
  make_archive "$T/backups/$UPDATE_DIR_REL/minecraft_backup_a.tar.zst" before-update
  server_running
  run_script "$ROLLBACK" --y --discard-old
  assert_rc 0 "$RC" "rollback exits 0"
  assert_missing "$T/server.pre-restore" "nothing kept with --discard-old"
}

test_rollback_carries_logs_over_from_the_live_tree() {
  setup
  make_archive "$T/backups/$UPDATE_DIR_REL/minecraft_backup_a.tar.zst" before-update
  server_running
  run_script "$ROLLBACK" --y
  assert_rc 0 "$RC" "rollback exits 0"
  assert_eq current-log "$(head -n1 "$T/server/logs/latest.log")" "logs/ survive the rollback"
}


# ── a renamed archive is not rolled back to silently ────────────────────────

test_a_renamed_old_archive_with_a_forged_newer_stamp_is_refused() {
  setup
  make_archive "$T/backups/$UPDATE_DIR_REL/minecraft_backup_2026-01-01_00-00-00.tar.zst" honest
  make_archive "$T/backups/$UPDATE_DIR_REL/minecraft_backup_2025-06-01_00-00-00.tar.zst" old
  # Someone who can rename files in the folder makes the old one look newest;
  # the sidecar stays under the old name and the mtime says June.
  mv "$T/backups/$UPDATE_DIR_REL/minecraft_backup_2025-06-01_00-00-00.tar.zst" "$T/backups/$UPDATE_DIR_REL/minecraft_backup_2026-12-31_00-00-00.tar.zst"
  touch -d "2025-06-01 00:10:00" "$T/backups/$UPDATE_DIR_REL/minecraft_backup_2026-12-31_00-00-00.tar.zst"
  server_running
  run_script "$ROLLBACK" --y
  assert_rc 1 "$RC" "the rollback refuses"
  assert_contains "$OUT" "Refusing to pick" "says why"
  assert_contains "$OUT" "--file" "points at an explicit choice"
  assert_not_logged "systemctl stop" "the server was never stopped"
  assert_file_content "$T/server/world/level.dat" current "world untouched"
}

test_a_legacy_archive_whose_mtime_matches_its_name_is_accepted() {
  setup
  make_archive "$T/backups/$UPDATE_DIR_REL/minecraft_backup_2026-01-01_00-00-00.tar.zst" legacy
  rm -rf "$T/backups/.meta"
  touch -d "2026-01-01 00:20:00" "$T/backups/$UPDATE_DIR_REL/minecraft_backup_2026-01-01_00-00-00.tar.zst"
  server_running
  run_script "$ROLLBACK" --y
  assert_rc 0 "$RC" "no sidecar, but the mtime backs the name"
  assert_file_content "$T/server/world/level.dat" legacy "world restored"
}


test_an_archive_whose_content_does_not_match_its_sidecar_is_refused() {
  setup
  make_archive "$T/backups/$UPDATE_DIR_REL/minecraft_backup_2026-01-01_00-00-00.tar.zst" honest
  # The file is replaced under its own name; the sidecar still names the old hash.
  make_archive "$T/elsewhere/planted.tar.zst" planted
  cp -f "$T/elsewhere/planted.tar.zst" "$T/backups/$UPDATE_DIR_REL/minecraft_backup_2026-01-01_00-00-00.tar.zst"
  server_running
  run_script "$ROLLBACK" --y
  assert_rc 1 "$RC" "the rollback refuses"
  assert_contains "$OUT" "does not match the hash" "says why"
  assert_not_logged "systemctl stop" "the server was never stopped"
  assert_file_content "$T/server/world/level.dat" current "world untouched"
}


test_a_legacy_archive_is_refused_when_the_descriptor_cannot_be_inspected() {
  setup
  make_archive "$T/backups/$UPDATE_DIR_REL/minecraft_backup_2026-01-01_00-00-00.tar.zst" legacy
  rm -rf "$T/backups/.meta"
  touch -d "2026-01-01 00:20:00" "$T/backups/$UPDATE_DIR_REL/minecraft_backup_2026-01-01_00-00-00.tar.zst"
  # stat fails for /dev/fd paths: the mtime fallback must not consult the path instead.
  cat > "$T/bin/stat" <<SH
#!/bin/bash
for a in "\$@"; do [[ "\$a" == /dev/fd/* ]] && exit 1; done
exec "$(PATH="${PATH#"$T/bin:"}" command -v stat)" "\$@"
SH
  chmod +x "$T/bin/stat"
  server_running
  run_script "$ROLLBACK" --y
  assert_rc 1 "$RC" "the rollback refuses"
  assert_contains "$OUT" "cannot be checked through /dev/fd" "fails closed with a clear message"
  assert_not_logged "systemctl stop" "the server was never stopped"
}

test_an_archive_swapped_after_the_open_is_not_rolled_back_to_by_name() {
  setup
  make_archive "$T/backups/$UPDATE_DIR_REL/minecraft_backup_2026-01-01_00-00-00.tar.zst" honest
  make_archive "$T/elsewhere/planted.tar.zst" planted
  # The name is re-pointed at another inode once the archive is open: the
  # stat of the path answers with the planted file's identity.
  local planted_id; planted_id="$(stat -c '%d:%i' "$T/elsewhere/planted.tar.zst")"
  cat > "$T/bin/stat" <<SH
#!/bin/bash
if [[ "\$1" == -c && "\$2" == "%d:%i" && "\$4" == *minecraft_backup_2026-01-01* ]]; then echo "$planted_id"; exit 0; fi
exec "$(PATH="${PATH#"$T/bin:"}" command -v stat)" "\$@"
SH
  chmod +x "$T/bin/stat"
  server_running
  run_script "$ROLLBACK" --y
  assert_rc 1 "$RC" "the rollback refuses"
  assert_contains "$OUT" "changed after it was opened" "says why"
  assert_file_content "$T/server/world/level.dat" current "world untouched"
}

test_rollback_refuses_before_unpacking_when_space_is_short() {
  setup
  make_archive "$T/backups/$UPDATE_DIR_REL/minecraft_backup_a.tar.zst" before-update
  server_running
  export DF_SHIM_AVAIL=10 DU_SHIM_BYTES=1000000
  run_script "$ROLLBACK" --y
  assert_rc 73 "$RC" "no space"
  assert_contains "$OUT" "Not enough free space" "says why"
  assert_not_logged "tar -x" "nothing is unpacked"
  assert_not_logged "systemctl stop" "the server was never stopped"
  assert_file_content "$T/server/world/level.dat" current "world untouched"
}

test_rollback_fails_when_the_server_does_not_come_back() {
  setup
  printf '#!/bin/bash\nexit 0\n' > "$T/bin/sleep"
  cat >> "$T/scripts/common/webhook.sh" <<'SH'
notify_success() { echo "NOTIFY $1"; }
SH
  make_archive "$T/backups/$UPDATE_DIR_REL/minecraft_backup_a.tar.zst" before-update
  server_running
  run_script "$ROLLBACK" --y
  assert_nonzero "$RC" "the run fails"
  assert_file_content "$T/server/world/level.dat" before-update "the files were rolled back"
  assert_not_contains "$OUT" "NOTIFY rollback_complete" "no success notification"
  assert_not_contains "$OUT" "Rollback complete" "not reported as complete"
  assert_contains "$OUT" "journalctl -u testinst.service" "says what to check"
}

run_tests
