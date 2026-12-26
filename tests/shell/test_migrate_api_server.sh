#!/bin/bash
# migrate.sh and the API wrapper: an installed wrapper is brought to the release
# pinned in api-server-release.json, downloaded from a local stand-in for GitHub
# releases. The suite is copied to a scratch folder so the pin can be rewritten;
# systemctl, sudo and screen are shims.
set -u
cd "$(dirname "${BASH_SOURCE[0]}")" || exit 1
source lib/assert.sh
source lib/fixture.sh

REPO_ROOT="$(cd ../.. && pwd)"

# make_release <version> <dist text>: a tarball shaped like the wrapper's release.
make_release() {
  local version="$1" text="$2" src
  src="$(mktemp -d "$T/rel.XXXXXX")"
  mkdir -p "$src/mc-api-server-$version/dist"
  local top="$src/mc-api-server-$version"
  printf '{"name":"mc-api-server","version":"%s","type":"module"}' "$version" > "$top/package.json"
  printf '{"name":"mc-api-server","version":"%s","lockfileVersion":3,"requires":true,"packages":{"":{"name":"mc-api-server","version":"%s"}}}' \
    "$version" "$version" > "$top/package-lock.json"
  echo 'import "./dist/index.js";' > "$top/index.js"
  echo "$text" > "$top/dist/index.js"
  mkdir -p "$T/releases/v$version"
  "$REAL_TAR" -czf "$T/releases/v$version/mc-api-server-$version.tar.gz" -C "$src" "mc-api-server-$version"
  rm -rf "$src"
}

# pin <version> [sha]: rewrite the scratch suite's pin (sha defaults to the built tarball's).
pin() {
  local version="$1" sha="${2:-}"
  if [[ -z "$sha" ]]; then
    sha="$(sha256sum "$T/releases/v$version/mc-api-server-$version.tar.gz" | cut -d' ' -f1)"
  fi
  printf '{"repository":"LetsGaming/minecraft-server-api","version":"%s","sha256":"%s"}\n' "$version" "$sha" \
    > "$SUITE/api-server-release.json"
}

setup() {
  T="$(mktemp -d "${TMPDIR:-/tmp}/mcsetup-migrate-api.XXXXXX")"
  SUITE="$T/suite"; ROOT="$T/root"; SCRIPTS="$ROOT/scripts/inst"; API="$ROOT/services/api-server"
  mkdir -p "$SUITE" "$SCRIPTS" "$ROOT/instances/inst" "$T/bin" "$T/state" "$T/releases"
  cp "$REPO_ROOT/migrate.sh" "$SUITE/"
  cp -r "$REPO_ROOT/migrate-lib" "$SUITE/"
  "$REAL_TAR" -C "$REPO_ROOT" --exclude=node_modules --exclude=src/scripts/api-server -cf - src | "$REAL_TAR" -C "$SUITE" -xf -
  cp -r "$SUITE/src/scripts/." "$SCRIPTS/"
  cat > "$SCRIPTS/common/variables.txt" <<VARS
USER="tester"
INSTANCE_NAME="inst"
SERVER_PATH="$ROOT/instances/inst"
BACKUPS_PATH="$T/backups"
USE_RCON="false"
RCON_HOST="localhost"
RCON_PORT="25575"
RCON_PASSWORD=""
WEBHOOK_URL=""
WEBHOOK_EVENTS=""
RESTART_ENABLED="false"
RESTART_INTERVAL_HOURS="12"
RESTART_SKIP_IF_EMPTY="true"
RESTART_WARN_SECONDS="30"
API_SERVER_ENABLED="true"
API_SERVER_PORT="3000"
API_SERVER_KEY=""
VARS
  for s in sudo systemctl screen; do cp "shims/$s" "$T/bin/$s"; done
  export SHIM_LOG="$T/shim.log" SHIM_STATE="$T/state" INSTANCE_NAME=inst
  : > "$SHIM_LOG"

  # A local stand-in for github.com/<repo>/releases/download, logging each request.
  node -e '
    const http = require("http"), fs = require("fs"), path = require("path");
    const [root, portFile, log] = process.argv.slice(1);
    http.createServer((req, res) => {
      fs.appendFileSync(log, req.url + "\n");
      const file = path.join(root, path.normalize(req.url));
      if (file.startsWith(root) && fs.existsSync(file)) { res.writeHead(200); res.end(fs.readFileSync(file)); }
      else { res.writeHead(404); res.end(); }
    }).listen(0, "127.0.0.1", function () { fs.writeFileSync(portFile, String(this.address().port)); });
  ' "$T/releases" "$T/port" "$T/requests.log" &
  SERVER_PID=$!
  for _ in $(seq 50); do [[ -s "$T/port" ]] && break; command sleep 0.1; done
  MC_API_SERVER_RELEASE_BASE="http://127.0.0.1:$(cat "$T/port")"
  export MC_API_SERVER_RELEASE_BASE
  : > "$T/requests.log"
}

teardown() {
  kill "$SERVER_PID" 2>/dev/null
  rm -rf "$T"
}

# An install from the submodule days: the wrapper's files, no .release.json.
unmanaged_install() {
  mkdir -p "$API/dist" "$API/logs"
  echo '{"name":"mc-api-server","version":"4.0.0"}' > "$API/package.json"
  echo 'import "./dist/index.js";' > "$API/index.js"
  echo "// old" > "$API/dist/index.js"
  echo "// stale" > "$API/dist/removed.js"
  echo '{"apiKey":"keep-me"}' > "$API/api-server-config.json"
  echo "old log" > "$API/logs/api-server.log"
}

migrate() {
  OUT="$(PATH="$T/bin:$PATH" bash "$SUITE/migrate.sh" "$SCRIPTS" --y --no-server-migrations "$@" 2>&1 < /dev/null)"
  RC=$?
}

test_an_unmanaged_install_is_replaced_by_the_pinned_release() {
  setup
  unmanaged_install
  make_release 4.1.0 "// new"
  pin 4.1.0
  migrate
  assert_rc 0 "$RC" "migrate succeeds"
  assert_contains "$OUT" "copy from before releases, 4.0.0 → release 4.1.0" "the preview names the old copy and the release"
  assert_file_content "$API/dist/index.js" "// new" "the release's code is installed"
  assert_missing "$API/dist/removed.js" "files the release does not ship are gone"
  assert_file_content "$API/api-server-config.json" '{"apiKey":"keep-me"}' "the config is kept"
  assert_file_content "$API/logs/api-server.log" "old log" "the logs are kept"
  assert_exists "$API/.release.json" "the release is recorded"
  assert_contains "$(cat "$T/requests.log")" "/v4.1.0/mc-api-server-4.1.0.tar.gz" "the pinned asset was downloaded"
  assert_contains "$OUT" "No systemd unit root-api-server.service" "a missing unit is reported, not restarted"
  assert_missing "$SCRIPTS/api-server" "nothing of the wrapper lands in the instance's scripts"

  migrate
  assert_contains "$OUT" "Everything is already up to date" "a second run has nothing to do"
  teardown
}

test_a_failed_download_leaves_the_running_wrapper_alone() {
  setup
  unmanaged_install
  pin 9.9.9 "$(printf '0%.0s' $(seq 64))"
  migrate
  assert_contains "$OUT" "previous install is unchanged" "the failure is reported"
  assert_contains "$OUT" "still runs 4.0.0" "the summary says what still runs"
  assert_file_content "$API/dist/index.js" "// old" "the old code is still in place"
  assert_missing "$API/.release.json" "no release is recorded"
  assert_not_logged "systemctl restart root-api-server.service" "the wrapper is not restarted"
  teardown
}

test_a_host_without_the_wrapper_downloads_nothing() {
  setup
  make_release 4.1.0 "// new"
  pin 4.1.0
  migrate
  assert_rc 0 "$RC" "migrate succeeds"
  assert_contains "$OUT" "Everything is already up to date" "nothing to do"
  assert_missing "$API" "no wrapper is installed"
  assert_eq "" "$(cat "$T/requests.log")" "nothing was downloaded"
  teardown
}

test_dry_run_changes_nothing() {
  setup
  unmanaged_install
  make_release 4.1.0 "// new"
  pin 4.1.0
  migrate --dry-run
  assert_contains "$OUT" "release 4.1.0" "the preview names the release"
  assert_file_content "$API/dist/index.js" "// old" "the install is untouched"
  assert_eq "" "$(cat "$T/requests.log")" "nothing was downloaded"
  teardown
}

test_a_failed_copy_leaves_the_scripts_and_restarts_the_server() {
  # S-019: a copy that fails (a full disk) after the server was stopped used
  # to leave an empty scripts folder and the server down.
  setup
  echo "# local edit" >> "$SCRIPTS/start.sh"
  chmod +x "$T/bin/"*   # copied shims lack the bit; without it PATH skips them
  touch "$SHIM_STATE/screen_running"
  cat > "$T/bin/cp" <<'SHIM'
#!/bin/bash
for a in "$@"; do [[ "$a" == *migrate-staging* ]] && { echo "cp: No space left on device" >&2; exit 1; }; done
exec /bin/cp "$@"
SHIM
  chmod +x "$T/bin/cp"
  migrate --restart # the server is only stopped when asked to, or to move its folder
  assert_nonzero "$RC" "the migration reports the failure"
  assert_contains "$OUT" "Undoing what it changed" "says it is undoing"
  assert_contains "$(cat "$SCRIPTS/start.sh")" "# local edit" "the scripts are the previous ones"
  assert_exists "$SCRIPTS/common/variables.txt" "with their variables.txt"
  assert_logged "systemctl stop inst.service" "the migration had stopped the server"
  assert_logged "systemctl start inst.service" "and starts it again"
  local leftovers
  leftovers="$(find "$ROOT/scripts" -maxdepth 1 -name 'inst.*' ! -name '*_backup_*' | head -n 3)"
  assert_eq "" "$leftovers" "no staging, preserve or old folder is left behind"
  teardown
}

# The prune engine's state under common/prune/: what a migration keeps and what it clears.
prune_state() {
  mkdir -p "$SCRIPTS/common/prune/cache/overworld" "$SCRIPTS/common/prune/tiles/overworld"
  echo '{"zones":[{"name":"base"}]}' > "$SCRIPTS/common/prune/settings.json"
  echo '{"plan":"p1","state":"applying"}' > "$SCRIPTS/common/prune/prune-apply.journal"
  echo '{}' > "$SCRIPTS/common/prune/p1.plan.json"
  echo 'meta' > "$SCRIPTS/common/prune/cache/overworld/r.0.0.meta"
  echo 'png' > "$SCRIPTS/common/prune/tiles/overworld/r.0.0.0123456789abcdef.png"
}

test_a_migration_keeps_prune_settings_and_journal_and_clears_plans_cache_and_tiles() {
  setup
  prune_state
  echo "# local edit" >> "$SCRIPTS/start.sh" # something to replace
  migrate
  assert_rc 0 "$RC" "migrate succeeds"
  assert_file_content "$SCRIPTS/common/prune/settings.json" '{"zones":[{"name":"base"}]}' "the saved settings and zones are kept"
  assert_file_content "$SCRIPTS/common/prune/prune-apply.journal" '{"plan":"p1","state":"applying"}' "the delete journal is kept"
  assert_missing "$SCRIPTS/common/prune/p1.plan.json" "plans are cleared"
  assert_missing "$SCRIPTS/common/prune/cache" "the scan cache is cleared"
  assert_missing "$SCRIPTS/common/prune/tiles" "the terrain tiles are cleared"
  assert_eq "700" "$(stat -c %a "$SCRIPTS/common/prune")" "the folder stays owner only"
  assert_contains "$OUT" "CLEAR   common/prune/  (3 plan, scan cache and terrain tile file(s)" "the clearing is one line"
  assert_not_contains "$OUT" "REMOVE  common/prune" "no line per cached file"
  teardown
}

test_prune_cache_files_alone_are_no_reason_to_migrate() {
  setup
  prune_state
  migrate
  assert_contains "$OUT" "Everything is already up to date" "nothing else changed, so nothing to do"
  assert_exists "$SCRIPTS/common/prune/tiles/overworld/r.0.0.0123456789abcdef.png" "and the tiles stay"
  teardown
}

test_a_migration_keeps_the_suites_own_state() {
  setup
  ( umask 077; mkdir -p "$SCRIPTS/.locks" "$SCRIPTS/common/migration-backups" )
  : > "$SCRIPTS/.locks/operation_inst.lock"
  echo "[Unit]" > "$SCRIPTS/common/migration-backups/inst.service.20261014-182144"
  echo "2026-10-14 unit_start_limits applied" > "$SCRIPTS/common/server-migrations.log"
  echo '{"seq":1,"phase":"start","status":"done"}' > "$SCRIPTS/common/upgrade-status.ndjson"
  echo "# local edit" >> "$SCRIPTS/start.sh" # something to replace
  migrate
  assert_rc 0 "$RC" "migrate succeeds"
  assert_exists "$SCRIPTS/.locks/operation_inst.lock" "the operation lock is kept"
  assert_eq "700" "$(stat -c %a "$SCRIPTS/.locks")" "the lock folder stays owner only"
  assert_file_content "$SCRIPTS/common/migration-backups/inst.service.20261014-182144" "[Unit]" "the replaced unit is kept"
  assert_eq "700" "$(stat -c %a "$SCRIPTS/common/migration-backups")" "and its folder stays owner only"
  assert_file_content "$SCRIPTS/common/server-migrations.log" "2026-10-14 unit_start_limits applied" "the migration record is kept"
  assert_file_content "$SCRIPTS/common/upgrade-status.ndjson" '{"seq":1,"phase":"start","status":"done"}' "the last job's status is kept"
  assert_not_contains "$OUT" "REMOVE  .locks" "none of it is reported as stale"
  assert_not_contains "$OUT" "REMOVE  common/" "none of it is reported as stale"
  teardown
}

test_the_suites_own_state_alone_is_no_reason_to_migrate() {
  setup
  mkdir -p "$SCRIPTS/.locks" "$SCRIPTS/common/migration-backups"
  : > "$SCRIPTS/.locks/operation_inst.lock"
  echo "x" > "$SCRIPTS/common/upgrade-status.ndjson"
  echo "x" > "$SCRIPTS/common/server-migrations.log"
  migrate
  assert_contains "$OUT" "Everything is already up to date" "nothing to do"
  teardown
}

test_a_migration_keeps_the_curseforge_key_file() {
  setup
  local key="$SCRIPTS/common/curseforge.txt"
  ( umask 077; echo 'CURSEFORGE_API_KEY="dummy"' > "$key" )
  cp -p "$key" "$T/key.expected"
  migrate
  assert_contains "$OUT" "Everything is already up to date" "the key file alone is no reason to migrate"
  echo "# local edit" >> "$SCRIPTS/start.sh" # something to replace
  migrate
  assert_rc 0 "$RC" "migrate succeeds"
  assert_exists "$key" "the key file is still there"
  cmp -s "$key" "$T/key.expected"
  assert_rc 0 $? "with the same content"
  assert_eq "600" "$(stat -c %a "$key" 2>/dev/null)" "and the same mode"
  assert_not_contains "$OUT" "REMOVE  common/curseforge.txt" "it is not reported as stale"
  teardown
}

test_an_install_without_a_curseforge_key_file_is_complete() {
  setup
  rm -f "$SCRIPTS/common/curseforge.txt"
  echo "# local edit" >> "$SCRIPTS/start.sh"
  migrate
  assert_rc 0 "$RC" "migrate succeeds"
  assert_not_contains "$OUT" "curseforge.txt" "the optional file is not mentioned"
  assert_missing "$SCRIPTS/common/curseforge.txt" "and none is made up"
  teardown
}

test_a_dry_run_skips_verification_and_the_completion_report() {
  setup
  rm "$SCRIPTS/smart_restart.sh" # an old install: the real run adds it
  migrate --dry-run
  assert_rc 0 "$RC" "the preview succeeds"
  assert_contains "$OUT" "ADD     smart_restart.sh" "the preview names what would change"
  assert_contains "$OUT" "This was a dry run: nothing was changed" "and says nothing was changed"
  assert_not_contains "$OUT" "Verification failed" "nothing is verified"
  assert_not_contains "$OUT" "Migration complete" "no completion report"
  assert_not_contains "$OUT" "Backup archive:" "no advice about an archive that was never made"
  assert_missing "$SCRIPTS/smart_restart.sh" "nothing was written"
  teardown
}

test_a_running_server_is_left_running_when_only_its_scripts_change() {
  setup
  chmod +x "$T/bin/"*
  touch "$SHIM_STATE/screen_running"
  echo "# local edit" >> "$SCRIPTS/start.sh"
  echo "# local edit" >> "$SCRIPTS/backup/backup.sh"
  migrate
  assert_rc 0 "$RC" "migrate succeeds"
  assert_not_contains "$(cat "$SCRIPTS/backup/backup.sh")" "# local edit" "the scripts are replaced"
  assert_not_logged "systemctl stop inst.service" "the server is not stopped"
  assert_not_logged "systemctl start inst.service" "nor started"
  assert_contains "$OUT" "start.sh changed: it applies at the server's next start" "a new start.sh is pointed out"
  teardown
}

test_restart_stops_and_starts_the_server_for_script_changes() {
  setup
  chmod +x "$T/bin/"*
  touch "$SHIM_STATE/screen_running"
  echo "# local edit" >> "$SCRIPTS/start.sh"
  migrate --restart
  assert_rc 0 "$RC" "migrate succeeds"
  assert_logged "systemctl stop inst.service" "the server is stopped"
  assert_logged "systemctl start inst.service" "and started again"
  teardown
}

test_a_running_operation_keeps_the_migration_out() {
  setup
  echo "# local edit" >> "$SCRIPTS/start.sh"
  mkdir -p "$SCRIPTS/.locks"
  echo "upgrade" > "$SCRIPTS/.locks/operation_inst.lock.kind"
  # Hold the lock the way an upgrade job does, for as long as the migration runs.
  ( exec 7> "$SCRIPTS/.locks/operation_inst.lock"; flock 7; sleep 30 ) &
  local holder=$!
  for _ in $(seq 50); do flock -n "$SCRIPTS/.locks/operation_inst.lock" true 2>/dev/null || break; command sleep 0.1; done
  migrate
  kill "$holder" 2>/dev/null; wait "$holder" 2>/dev/null
  assert_nonzero "$RC" "the migration stops"
  assert_contains "$OUT" "Another operation (upgrade) is running for 'inst'" "and says why"
  assert_contains "$(cat "$SCRIPTS/start.sh")" "# local edit" "nothing was changed"
  teardown
}

test_a_leftover_submodule_folder_in_the_checkout_is_not_copied() {
  setup
  mkdir -p "$SUITE/src/scripts/minecraft-server-manager/src"
  echo "x" > "$SUITE/src/scripts/minecraft-server-manager/src/a.js"
  echo "# local edit" >> "$SCRIPTS/start.sh" # something to replace
  migrate
  assert_rc 0 "$RC" "migrate succeeds"
  assert_missing "$SCRIPTS/minecraft-server-manager" "the leftover is not copied into the instance"
  assert_contains "$OUT" "src/scripts/minecraft-server-manager/ in this checkout is left over" "and it is pointed out"
  migrate
  assert_contains "$OUT" "Everything is already up to date" "so the next run has nothing to remove"
  teardown
}

# A shim that reports the unit inactive and records its calls.
inactive_systemctl() {
  cat > "$T/bin/systemctl" <<'SHIM'
#!/bin/bash
echo "systemctl $*" >> "$SHIM_LOG"
[[ "$1" == is-active ]] && exit 3
exit 0
SHIM
  chmod +x "$T/bin/systemctl"
}

test_another_instance_whose_name_starts_with_this_ones_is_not_this_server() {
  setup
  chmod +x "$T/bin/"*
  inactive_systemctl
  touch "$SHIM_STATE/screen_running"
  export SCREEN_SHIM_SESSION=inst2
  echo "# local edit" >> "$SCRIPTS/start.sh"
  migrate
  assert_rc 0 "$RC" "migrate succeeds"
  assert_contains "$OUT" "Server is not running" "a session named inst2 is not inst"
  assert_not_contains "$OUT" "currently running" "so it is not reported as running"
  unset SCREEN_SHIM_SESSION
  teardown
}

test_a_server_that_does_not_stop_aborts_before_anything_is_replaced() {
  setup
  chmod +x "$T/bin/"*
  cp shims/sleep "$T/bin/sleep"; chmod +x "$T/bin/sleep"
  # stop reports success but the unit stays active
  cat > "$T/bin/systemctl" <<'SHIM'
#!/bin/bash
echo "systemctl $*" >> "$SHIM_LOG"
[[ "$1" == is-active ]] && { echo active; exit 0; }
exit 0
SHIM
  chmod +x "$T/bin/systemctl"
  touch "$SHIM_STATE/screen_running"
  echo "# local edit" >> "$SCRIPTS/start.sh"
  migrate --restart
  assert_nonzero "$RC" "the migration stops"
  assert_contains "$OUT" "is still running after the stop" "says why"
  assert_contains "$(cat "$SCRIPTS/start.sh")" "# local edit" "the scripts were not replaced"
  teardown
}

test_the_lock_files_keep_their_identity_across_the_swap() {
  setup
  mkdir -p "$SCRIPTS/.locks"
  : > "$SCRIPTS/.locks/operation_inst.lock"
  local before after
  before="$(stat -c %i "$SCRIPTS/.locks/operation_inst.lock")"
  echo "# local edit" >> "$SCRIPTS/start.sh"
  migrate
  assert_rc 0 "$RC" "migrate succeeds"
  after="$(stat -c %i "$SCRIPTS/.locks/operation_inst.lock")"
  assert_eq "$before" "$after" "the held lock is on the same file in the new tree"
  teardown
}

test_only_the_newest_migration_archives_of_this_instance_are_kept() {
  setup
  local stamp
  for stamp in 20250101_000000 20250102_000000 20250103_000000 20250104_000000 20250105_000000 20250106_000000 20250107_000000; do
    : > "$ROOT/scripts/inst_backup_$stamp.tar.gz"
    : > "$ROOT/scripts/inst2_backup_$stamp.tar.gz"
  done
  echo "# local edit" >> "$SCRIPTS/start.sh"
  migrate
  assert_rc 0 "$RC" "migrate succeeds"
  assert_missing "$ROOT/scripts/inst_backup_20250101_000000.tar.gz" "the oldest archive is pruned"
  assert_missing "$ROOT/scripts/inst_backup_20250103_000000.tar.gz" "so is the third oldest"
  assert_exists "$ROOT/scripts/inst_backup_20250104_000000.tar.gz" "the newest few stay"
  assert_exists "$ROOT/scripts/inst_backup_20250107_000000.tar.gz" "including the last"
  assert_exists "$ROOT/scripts/inst2_backup_20250101_000000.tar.gz" "another instance's archives are not touched"
  teardown
}

test_a_failure_after_the_instance_folder_moved_puts_it_back() {
  setup
  chmod +x "$T/bin/"*
  mv "$ROOT/instances/inst" "$ROOT/inst"
  rmdir "$ROOT/instances"
  sed -i "s|^SERVER_PATH=.*|SERVER_PATH=\"$ROOT/inst\"|" "$SCRIPTS/common/variables.txt"
  echo "# local edit" >> "$SCRIPTS/start.sh"
  cat > "$T/bin/cp" <<'SHIM'
#!/bin/bash
for a in "$@"; do [[ "$a" == *migrate-staging* ]] && { echo "cp: No space left on device" >&2; exit 1; }; done
exec /bin/cp "$@"
SHIM
  chmod +x "$T/bin/cp"
  migrate
  assert_nonzero "$RC" "the migration reports the failure"
  assert_exists "$ROOT/inst" "the instance folder is back where it was"
  assert_missing "$ROOT/instances/inst" "and not left in the new layout"
  assert_contains "$(cat "$SCRIPTS/common/variables.txt")" "SERVER_PATH=\"$ROOT/inst\"" "SERVER_PATH is the old one again"
  teardown
}

test_without_a_terminal_the_missing_confirmation_is_explained() {
  setup
  chmod +x "$T/bin/"*
  echo "# local edit" >> "$SCRIPTS/backup/backup.sh"
  OUT="$(PATH="$T/bin:$PATH" bash "$SUITE/migrate.sh" "$SCRIPTS" --no-server-migrations 2>&1 < /dev/null)"; RC=$?
  assert_rc 1 "$RC" "nothing was confirmed"
  assert_contains "$OUT" "--y" "says which flag to pass"
  assert_contains "$(cat "$SCRIPTS/backup/backup.sh")" "# local edit" "nothing was changed"
  teardown
}

run_tests
