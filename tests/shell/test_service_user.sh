#!/bin/bash
# Tests for src/setup/management/service_user.sh. Nothing here creates a user or
# touches an ACL: --print-sudoers and --dry-run only print, and the unit patch is
# pointed at a scratch directory.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/lib/assert.sh"
source "$HERE/lib/fixture.sh"

ROOT="$(cd "$HERE/../.." && pwd)"
SU="$ROOT/src/setup/management/service_user.sh"
TOOLS=(--bash-path /usr/bin/bash --node-path /usr/bin/node --screen-path /usr/bin/screen --systemctl-path /usr/bin/systemctl)

setup() {
  make_fixture; trap cleanup_fixture EXIT
  mkdir -p "$T/server/config" "$T/server/world/stats" "$T/server/world/serverconfig" "$T/server/plugins"
  : > "$T/server/server.properties"
  # The rules are only written for the account that owns the deployed scripts.
  ME="$(id -un)"
  if [[ "$(id -u)" == 0 ]]; then ME=nobody; chown -R "$ME" "$T/scripts"; fi
  set_server_user "$ME"
}

set_server_user() { sed -i "s|^USER=.*|USER=\"$1\"|" "$T/scripts/common/variables.txt"; }

# Runs a dry run that has to be refused; sets OUT and RC.
refused_run() {
  RC=0
  OUT="$(bash "$SU" --scripts-dir "$T/scripts" --user mcapi-test-zz "${TOOLS[@]}" --dry-run 2>&1)" || RC=$?
}

test_the_sudoers_rules_name_exact_scripts_and_nothing_broad() {
  setup
  local out
  out="$(bash "$SU" --scripts-dir "$T/scripts" --user mcapi-test "${TOOLS[@]}" --print-sudoers)"
  assert_contains "$out" "mcapi-test ALL=($ME) NOPASSWD:" "scripts run as the server user"
  assert_contains "$out" "/usr/bin/bash $T/scripts/backup/backup.sh," "a script is named exactly"
  assert_contains "$out" "/usr/bin/node $T/scripts/world/prune-chunks.js *," "the prune script with its arguments"
  assert_contains "$out" "/usr/bin/bash $T/scripts/backup/restore.sh --file $T/backups/* --y," "restore only of an archive in the backups folder, confirmed"
  assert_contains "$out" "/usr/bin/bash $T/scripts/backup/backup.sh --archive," "backup with --archive"
  assert_contains "$out" "Cmnd_Alias MCS_TESTINST_UNIT" "alias names are upper case (S-005)"
  assert_contains "$out" "/usr/bin/systemctl restart testinst.service," "the unit's own restart"
  assert_contains "$out" "/usr/bin/screen -S testinst -X stuff *" "console input only for this session"
  assert_not_contains "$out" "ALL=(ALL)" "no grant to run as anyone"
  assert_not_contains "$out" "NOPASSWD: ALL" "no blanket command grant"
  # A wildcard may follow a script as its arguments, never sit in the path.
  assert_eq "" "$(printf '%s\n' "$out" | grep -E '/[^ ,]*\*[^ ,]*\.(sh|js)' || true)" "no wildcard in a script path"
  assert_not_contains "$out" "systemctl enable" "no unit installation"
}

test_the_generated_rules_parse() {
  setup
  if ! command -v visudo > /dev/null 2>&1; then skip "visudo parses the rules" "visudo is not installed"; return; fi
  bash "$SU" --scripts-dir "$T/scripts" --user mcapi-test "${TOOLS[@]}" --print-sudoers > "$T/rules"
  visudo -cf "$T/rules" > /dev/null && _ok "visudo accepts the rules" || _bad "visudo accepts the rules"
}

test_a_dry_run_plans_the_user_and_the_grants_and_changes_nothing() {
  setup
  local out
  out="$(bash "$SU" --scripts-dir "$T/scripts" --user mcapi-test-zz "${TOOLS[@]}" --dry-run 2>&1)"
  assert_contains "$out" "useradd --system --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin mcapi-test-zz" "an unprivileged system user"
  assert_contains "$out" "setfacl -R -P -m u:mcapi-test-zz:rX $T/server" "read on the server folder"
  assert_contains "$out" "setfacl -R -P -m u:mcapi-test-zz:rwX $T/server/config" "write on a config folder"
  assert_contains "$out" "setfacl -P -m u:mcapi-test-zz:rwX $T/server/server.properties" "write on server.properties only as a file"
  assert_contains "$out" "setfacl -R -P -m u:mcapi-test-zz:rwX $T/server/world/stats" "write on the stats folder"
  assert_not_contains "$out" "rwX $T/server/plugins" "never write on plugins/, where jars run as the owner (S-004)"
  assert_contains "$out" "$T/backups -type d -exec setfacl" "write on the backups folders, not their archives"
  assert_not_contains "$out" "rwX $T/server " "never write on the whole server folder"
  assert_not_contains "$out" "rwX $T/server/world " "never write on the world"
  assert_missing "$T/etc-sudoers" "nothing was installed"
}

test_the_service_user_cannot_be_root_or_the_server_user() {
  setup
  local rc=0
  bash "$SU" --scripts-dir "$T/scripts" --user "$ME" "${TOOLS[@]}" --dry-run > /dev/null 2>&1 || rc=$?
  assert_rc 2 "$rc" "the server user is refused"
  rc=0
  bash "$SU" --scripts-dir "$T/scripts" --user root "${TOOLS[@]}" --dry-run > /dev/null 2>&1 || rc=$?
  assert_rc 2 "$rc" "root is refused"
  rc=0
  bash "$SU" --scripts-dir "$T/scripts" --user 'bad name' "${TOOLS[@]}" --dry-run > /dev/null 2>&1 || rc=$?
  assert_rc 2 "$rc" "an invalid name is refused"
}

test_root_as_the_server_user_is_refused() {
  setup
  set_server_user root
  refused_run
  assert_rc 1 "$RC" "root is refused as the server user"
  assert_contains "$OUT" "UID 0" "the message says why"
  assert_not_contains "$OUT" "would run" "nothing is planned"

  # A second account with UID 0 under another name.
  cat > "$T/bin/id" <<'SH'
#!/bin/bash
if [[ "$1" == -u && "${2:-}" == toor ]]; then echo 0; exit 0; fi
exec /usr/bin/id "$@"
SH
  chmod +x "$T/bin/id"
  set_server_user toor
  refused_run
  assert_rc 1 "$RC" "an account with UID 0 is refused"
  assert_contains "$OUT" "UID 0" "the message says why"
  assert_not_contains "$OUT" "would run" "nothing is planned"
}

test_a_server_user_that_does_not_own_the_scripts_folder_is_refused() {
  setup
  local other=daemon
  set_server_user "$other"
  refused_run
  assert_rc 1 "$RC" "another account is refused"
  assert_contains "$OUT" "'$other' in variables.txt does not own $T/scripts" "the user and folder are named"
  assert_contains "$OUT" "run this again" "the message says what to do"
  assert_not_contains "$OUT" "would run" "nothing is planned"

  set_server_user no-such-user-zz
  refused_run
  assert_rc 1 "$RC" "an account that does not exist is refused"
  assert_contains "$OUT" "does not exist" "the message says why"
}

# /etc stands for any folder the server user does not own.
test_a_data_folder_the_server_user_does_not_own_is_refused() {
  setup
  local key
  for key in SERVER_PATH BACKUPS_PATH; do
    cp "$T/scripts/common/variables.txt" "$T/variables.saved"
    sed -i "s|^$key=.*|$key=\"/etc\"|" "$T/scripts/common/variables.txt"
    refused_run
    assert_rc 1 "$RC" "$key=/etc is refused"
    assert_not_contains "$OUT" "setfacl" "$key: nothing is granted"
    assert_contains "$OUT" "$key" "$key: names the setting"
    cp "$T/variables.saved" "$T/scripts/common/variables.txt"
  done
}

test_a_symlink_to_a_foreign_folder_does_not_pass_as_a_data_folder() {
  setup
  ln -s /etc "$T/linked"
  sed -i "s|^BACKUPS_PATH=.*|BACKUPS_PATH=\"$T/linked\"|" "$T/scripts/common/variables.txt"
  refused_run
  assert_rc 1 "$RC" "the link's target is what counts"
  assert_not_contains "$OUT" "setfacl" "nothing is granted"
}

test_a_data_path_with_dot_components_is_refused() {
  setup
  sed -i "s|^BACKUPS_PATH=.*|BACKUPS_PATH=\"$T/backups/not-there/../../elsewhere\"|" "$T/scripts/common/variables.txt"
  refused_run
  assert_rc 2 "$RC" "a path with .. is refused"
  assert_not_contains "$OUT" "setfacl" "nothing is granted"
}

test_grants_inside_the_data_folders_are_made_as_the_server_user() {
  setup
  local sudo_bin
  sudo_bin="$(PATH="${PATH#"$T/bin:"}" command -v sudo || true)"
  if [[ -z "$sudo_bin" ]] || ! "$sudo_bin" -n true 2> /dev/null; then
    skip "grants as the server user" "needs passwordless sudo to run the dry run as root"
    return
  fi
  local out
  out="$("$sudo_bin" -n bash "$SU" --scripts-dir "$T/scripts" --user mcapi-test-zz "${TOOLS[@]}" --dry-run 2>&1)"
  assert_contains "$out" "runuser -u $ME -- setfacl -R -P -m u:mcapi-test-zz:rX $T/server" "the server folder grant runs as its owner"
  assert_contains "$out" "runuser -u $ME -- find $T/backups -type d" "the backups grant runs as its owner"
  assert_contains "$out" "runuser -u $ME -- setfacl -P -m u:mcapi-test-zz:x $T/backups" "traverse on a folder the server user owns runs as that user"
  assert_not_contains "$out" $'x /tmp\n' "a folder everyone may already pass through gets no grant"
}

test_a_private_folder_of_someone_else_inside_the_server_users_tree_gets_no_grant() {
  setup
  local sudo_bin
  sudo_bin="$(PATH="${PATH#"$T/bin:"}" command -v sudo || true)"
  if [[ -z "$sudo_bin" ]] || ! "$sudo_bin" -n true 2> /dev/null; then
    skip "foreign folder on the way" "needs passwordless sudo"
    return
  fi
  mkdir -p "$T/locked/backups"
  "$sudo_bin" -n chown root:root "$T/locked"
  "$sudo_bin" -n chmod 750 "$T/locked"
  sed -i "s|^BACKUPS_PATH=.*|BACKUPS_PATH=\"$T/locked/backups\"|" "$T/scripts/common/variables.txt"
  RC=0
  OUT="$("$sudo_bin" -n bash "$SU" --scripts-dir "$T/scripts" --user mcapi-test-zz "${TOOLS[@]}" --dry-run 2>&1)" || RC=$?
  "$sudo_bin" -n chown "$ME" "$T/locked"
  assert_not_contains "$OUT" "x $T/locked"$'\n' "root grants nothing on it"
  assert_contains "$OUT" "Refusing $T/locked" "and says which folder"
  assert_rc 1 "$RC" "the run reports the failure"
}

test_a_path_sudoers_cannot_take_literally_is_refused() {
  setup
  mkdir -p "$T/with space/common"
  cp "$T/scripts/common/variables.txt" "$T/with space/common/"
  local rc=0
  bash "$SU" --scripts-dir "$T/with space" --user mcapi-test "${TOOLS[@]}" --dry-run > /dev/null 2>&1 || rc=$?
  assert_rc 2 "$rc" "a space in the scripts path is refused"
}

test_a_symlink_planted_in_the_instance_is_never_followed() {
  setup
  mkdir -p "$T/outside"
  rm -rf "$T/server/config"
  ln -s "$T/outside" "$T/server/config"
  local out rc=0
  out="$(bash "$SU" --scripts-dir "$T/scripts" --user mcapi-test-zz "${TOOLS[@]}" --dry-run 2>&1)" || rc=$?
  assert_rc 1 "$rc" "the run reports the refused path"
  assert_contains "$out" "Refusing $T/server/config" "the symlinked folder is named"
  assert_eq 0 "$(grep -c "would run: setfacl.* $T/server/config$" <<< "$out" || true)" "no setfacl call is made for it"
}

test_a_symlinked_parent_of_a_target_is_refused() {
  setup
  mkdir -p "$T/outside/stats"
  rm -rf "$T/server/world"
  ln -s "$T/outside" "$T/server/world"
  local out rc=0
  out="$(bash "$SU" --scripts-dir "$T/scripts" --user mcapi-test-zz "${TOOLS[@]}" --dry-run 2>&1)" || rc=$?
  assert_rc 1 "$rc" "the run reports the refused path"
  assert_contains "$out" "Refusing $T/server/world/stats" "the stats folder behind the link is refused"
  assert_not_contains "$out" "rwX $T/server/world/stats" "no write grant behind the link"
}

test_a_level_name_with_a_path_in_it_gets_no_stats_grant() {
  setup
  mkdir -p "$T/server/../etc-target/stats"
  echo "level-name=../etc-target" > "$T/server/server.properties"
  local out
  out="$(bash "$SU" --scripts-dir "$T/scripts" --user mcapi-test-zz "${TOOLS[@]}" --dry-run 2>&1)"
  assert_contains "$out" "is not a plain folder name" "the level name is rejected"
  assert_eq 0 "$(grep -c "would run:.*etc-target" <<< "$out" || true)" "no call reaches the folder it points at"
}

test_the_unit_gets_umask_once_and_the_old_unit_is_kept() {
  setup
  mkdir -p "$T/units"
  printf '[Unit]\nDescription=x\n\n[Service]\nUser=tester\nExecStart=/bin/true\n' > "$T/units/testinst.service"
  # shellcheck source=/dev/null
  ( source "$SU"
    SU_UNIT_DIR="$T/units" SU_INSTANCE=testinst SU_DRY_RUN=false
    su_patch_unit > /dev/null
    su_patch_unit > /dev/null )
  assert_eq 1 "$(grep -c '^UMask=0002' "$T/units/testinst.service")" "UMask is added exactly once"
  assert_exists "$T/units/testinst.service.pre-service-user" "the old unit is kept"
  assert_eq "[Service]" "$(grep -B1 '^UMask=' "$T/units/testinst.service" | head -n 1)" "it sits right under [Service]"
}

run_tests
