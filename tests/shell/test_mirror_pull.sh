#!/bin/bash
# Tests for src/mirror/bin/pull.sh: a source instance "src" really exports, the
# ssh shim makes its export folder the "remote", and the target instance "tgt"
# pulls and swaps. rsync is the real one (MC_TEST_REAL_TOOLS=1).
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$HERE/lib/assert.sh"
source "$HERE/lib/fixture.sh"
source "$HERE/lib/mirror_fixture.sh"

TW="$T/tgt/server/world/dimensions"

# Source exported once; target running with its own world, a plot dimension and
# the settings of a pull job.
pull_setup() {
  make_fixture; trap cleanup_fixture EXIT
  if ! have_real_rsync; then skip "mirror pull" "needs the real rsync (MC_TEST_REAL_TOOLS=1)"; return 1; fi
  mk_instance src source
  mk_instance tgt target
  TW="$T/tgt/server/world/dimensions"
  mkdir -p "$TW/fabricplots/plots/region"
  echo "plot-build" > "$TW/fabricplots/plots/region/r.0.0.mca"
  mkdir -p "$T/tgt/mirror/ssh"
  echo "key" > "$T/tgt/mirror/ssh/id_ed25519"
  echo "pinned" > "$T/tgt/mirror/ssh/known_hosts"
  mirror_set "$T/tgt" MIRROR_REMOTE "mcsync@source.test"
  mirror_set "$T/tgt" MIRROR_RETRIES 1
  mirror_set "$T/tgt" MIRROR_RETRY_DELAY 0
  server_running
  export SCREEN_SHIM_SAVE_LOG="$T/src/server/logs/latest.log"
  run_job src "$EXPORT_SH"
  [[ "$RC" == 0 ]] || { echo "setup export failed: $OUT"; return 1; }
  export SSH_SHIM_ROOT="$T/src/mirror/export"
  # the target's own log must carry the version the source reports
  echo "[00:00:00] [ServerMain/INFO]: Starting minecraft server version 26.3" > "$T/tgt/server/logs/latest.log"
  rm -f "$T/tgt/calls"
  unset SCREEN_SHIM_SAVE_LOG
}

# Rebuilds the source world and exports it again (the save must be confirmed).
reexport() { # label [regions]
  mirror_world "$T/src/server" "$1" "${2:-4}"
  SCREEN_SHIM_SAVE_LOG="$T/src/server/logs/latest.log" run_job src "$EXPORT_SH"
  [[ "$RC" == 0 ]] || echo "re-export failed: $OUT"
}

calls() { cat "$T/tgt/calls" 2> /dev/null | tr '\n' ' '; }
region() { cat "$TW/minecraft/overworld/region/$1" 2> /dev/null; }
plots_sum() { (cd "$TW/fabricplots" && find . -type f -exec sha256sum {} + | sort | sha256sum | cut -d' ' -f1); }
outside_sum() { (cd "$T/tgt/server/world" && find . -type f ! -path './dimensions/minecraft/overworld/region/*' ! -path './dimensions/minecraft/overworld/entities/*' ! -path './dimensions/minecraft/overworld/poi/*' -exec sha256sum {} + | sort | sha256sum | cut -d' ' -f1); }

test_a_pull_swaps_the_mirrored_chunk_folders_and_nothing_else() {
  pull_setup || return 0
  local before_plots before_outside
  before_plots="$(plots_sum)"; before_outside="$(outside_sum)"
  run_job tgt "$PULL_SH"
  assert_rc 0 "$RC" "pulled and applied"
  assert_eq "src-region-0" "$(region r.0.0.mca)" "the region files are the source's"
  assert_eq "src-entities" "$(cat "$TW/minecraft/overworld/entities/r.0.0.mca")" "so are entities"
  assert_eq "src-poi" "$(cat "$TW/minecraft/overworld/poi/r.0.0.mca")" "and points of interest"
  assert_eq "$before_plots" "$(plots_sum)" "the plot dimension is untouched"
  assert_eq "tgt-border" "$(cat "$TW/minecraft/overworld/data/minecraft/world_border.dat")" "the dimension's own data folder is untouched"
  assert_eq "tgt" "$(cat "$T/tgt/server/world/level.dat")" "level.dat is untouched"
  assert_eq "$(mirror_manifest_get snapshot "$T/src/mirror/export/LATEST")" "$(cat "$T/tgt/mirror/sync/APPLIED")" "the applied snapshot is recorded"
  assert_eq "stop start " "$(calls)" "the server was stopped once and started once"
  assert_missing "$T/tgt/mirror/sync/rollback" "the replaced folders are dropped after a good start"
  assert_missing "$T/tgt/mirror/sync/cache/minecraft/overworld/region" "no second copy of the world stays in the cache"
  assert_contains "$(cat "$T/tgt/server/world/dimensions/minecraft/overworld/region/r.0.0.mca")" "src" "(sanity) the live copy is the new one"
}

mirror_manifest_get() { awk -F= -v k="$1" '$1 == k { sub(/^[^=]*=/, ""); print; exit }' "$2"; }

test_pulling_the_same_snapshot_again_does_nothing_unless_forced() {
  pull_setup || return 0
  run_job tgt "$PULL_SH"
  rm -f "$T/tgt/calls"
  run_job tgt "$PULL_SH"
  assert_rc 0 "$RC" "second run succeeds"
  assert_contains "$OUT" "already applied" "and says so"
  assert_eq "" "$(calls)" "the server is not restarted"
  run_job tgt "$PULL_SH" --force
  assert_rc 0 "$RC" "--force re-applies"
  assert_eq "stop start " "$(calls)" "with a restart"
}

test_a_server_that_was_already_stopped_stays_stopped() {
  pull_setup || return 0
  rm -f "$SHIM_STATE/screen_running"
  run_job tgt "$PULL_SH"
  assert_rc 0 "$RC" "applied"
  assert_contains "$OUT" "left stopped" "the log says the server was left stopped"
  assert_eq "" "$(calls)" "no start or stop was issued"
  assert_eq "src-region-0" "$(region r.0.0.mca)" "the swap happened"
}

test_a_much_smaller_snapshot_is_refused_unless_forced() {
  pull_setup || return 0
  reexport tiny 1
  run_job tgt "$PULL_SH"
  assert_rc 65 "$RC" "the shrink guard refuses it"
  assert_contains "$OUT" "has 1 region files" "and gives the counts"
  assert_eq "tgt-region-0" "$(region r.0.0.mca)" "the mirror is untouched"
  assert_eq "" "$(calls)" "the server was never stopped"
  run_job tgt "$PULL_SH" --force
  assert_rc 0 "$RC" "--force accepts a real shrink"
  assert_eq "tiny-region-0" "$(region r.0.0.mca)" "and applies it"
}

test_a_snapshot_without_region_files_is_refused_even_when_forced() {
  pull_setup || return 0
  reexport empty 0
  run_job tgt "$PULL_SH" --force
  assert_rc 65 "$RC" "an empty snapshot is never applied"
  assert_contains "$OUT" "no region files" "and says why"
  assert_eq "tgt-region-0" "$(region r.0.0.mca)" "the mirror is untouched"
}

test_a_version_mismatch_is_refused_by_default_and_a_warning_when_allowed() {
  pull_setup || return 0
  echo "[00:00:00] [ServerMain/INFO]: Starting minecraft server version 26.2" > "$T/tgt/server/logs/latest.log"
  run_job tgt "$PULL_SH"
  assert_rc 65 "$RC" "different Minecraft versions are refused"
  assert_contains "$OUT" "version mismatch" "and named"
  mirror_set "$T/tgt" MIRROR_REQUIRE_SAME_VERSION false
  run_job tgt "$PULL_SH"
  assert_rc 0 "$RC" "allowed when configured"
  assert_contains "$OUT" "version mismatch" "but still reported"
}

test_a_differing_worldgen_mod_set_warns_and_can_refuse() {
  pull_setup || return 0
  rm -f "$T/tgt/server/mods/"*
  run_job tgt "$PULL_SH"
  assert_rc 0 "$RC" "a warning by default"
  assert_contains "$OUT" "worldgen mods differ" "names the mismatch"
  mirror_set "$T/tgt" MIRROR_PARITY refuse
  run_job tgt "$PULL_SH" --force
  assert_rc 65 "$RC" "refused when MIRROR_PARITY=refuse"
  mirror_set "$T/tgt" MIRROR_PARITY off
  run_job tgt "$PULL_SH" --force
  assert_rc 0 "$RC" "silent when off"
  assert_not_contains "$OUT" "worldgen mods differ" "nothing reported"
}

test_implausible_manifest_sizes_are_refused_before_any_arithmetic_wraps() {
  pull_setup || return 0
  sed -i "s/^bytes=.*/bytes=99999999999999999999/" "$T/src/mirror/export/LATEST"
  run_job tgt "$PULL_SH"
  assert_rc 65 "$RC" "a 20-digit size is refused"
  assert_contains "$OUT" "not plausible" "and called implausible"
  assert_eq "" "$(calls)" "the server was never stopped"
}

test_a_configured_snapshot_cap_refuses_a_bigger_snapshot() {
  pull_setup || return 0
  sed -i "s/^bytes=.*/bytes=3221225472/" "$T/src/mirror/export/LATEST"
  mirror_set "$T/tgt" MIRROR_MAX_SNAPSHOT_GB 2
  run_job tgt "$PULL_SH"
  assert_rc 65 "$RC" "3 GiB is over a 2 GiB cap"
  assert_contains "$OUT" "MIRROR_MAX_SNAPSHOT_GB" "and names the setting"
}

test_a_non_canonical_manifest_number_is_refused() {
  pull_setup || return 0
  sed -i "s/^created_epoch=\(.*\)/created_epoch=0\1/" "$T/src/mirror/export/LATEST"
  run_job tgt "$PULL_SH"
  assert_rc 65 "$RC" "a leading zero (octal in the shell) is refused"
  sed -i "s/^created_epoch=0/created_epoch=/; s/^files=\(.*\)/files=0\1/" "$T/src/mirror/export/LATEST"
  run_job tgt "$PULL_SH"
  assert_rc 65 "$RC" "so is one in the sizes"
  assert_eq "" "$(calls)" "the server was never stopped"
}

test_a_source_that_sends_more_than_it_declared_is_stopped_during_the_transfer() {
  pull_setup || return 0
  # a 6 MiB region file, a manifest that declares 1000 bytes, and a slow link
  mirror_world "$T/src/server" big 1
  head -c 6291456 /dev/zero > "$T/src/server/world/dimensions/minecraft/overworld/region/r.0.0.mca"
  SCREEN_SHIM_SAVE_LOG="$T/src/server/logs/latest.log" run_job src "$EXPORT_SH"
  sed -i "s/^bytes=.*/bytes=1000/" "$T/src/mirror/export/LATEST"
  mirror_set "$T/tgt" MIRROR_TRANSFER_SLACK_MB 0
  mirror_set "$T/tgt" MIRROR_BWLIMIT_KIB 2000
  run_job tgt "$PULL_SH"
  assert_rc 1 "$RC" "the pull fails"
  assert_contains "$OUT" "sending more than its manifest declared" "and says why"
  assert_eq "" "$(calls)" "the server was never stopped"
  assert_eq "tgt-region-0" "$(region r.0.0.mca)" "the mirror is untouched"
}

test_the_transfer_caps_the_size_of_a_single_file() {
  pull_setup || return 0
  run_job tgt "$PULL_SH"
  assert_logged "--max-size=2G" "rsync is told the largest region file it may fetch"
}

test_an_old_snapshot_is_refused() {
  pull_setup || return 0
  local f="$T/src/mirror/export/LATEST"
  sed -i "s/^created_epoch=.*/created_epoch=$(($(date +%s) - 100 * 3600))/" "$f"
  run_job tgt "$PULL_SH"
  assert_rc 65 "$RC" "a stale snapshot is refused"
  assert_contains "$OUT" "is the export timer running" "with a pointer to the cause"
}

test_too_little_space_changes_nothing_not_even_the_old_rollback() {
  pull_setup || return 0
  mkdir -p "$T/tgt/mirror/sync/rollback/minecraft/overworld/region"
  echo "old-rollback" > "$T/tgt/mirror/sync/rollback/minecraft/overworld/region/r.0.0.mca"
  export DF_SHIM_AVAIL=1000
  run_job tgt "$PULL_SH"
  assert_rc 73 "$RC" "exit 73"
  assert_eq "old-rollback" "$(cat "$T/tgt/mirror/sync/rollback/minecraft/overworld/region/r.0.0.mca")" "the previous rollback copy is intact"
  assert_eq "tgt-region-0" "$(region r.0.0.mca)" "the mirror is untouched"
  assert_eq "" "$(calls)" "the server was not stopped"
}

test_a_dry_run_checks_everything_and_changes_nothing() {
  pull_setup || return 0
  run_job tgt "$PULL_SH" --dry-run
  assert_rc 0 "$RC" "the dry run passes"
  assert_contains "$OUT" "dry run" "and says so"
  assert_eq "tgt-region-0" "$(region r.0.0.mca)" "the mirror is untouched"
  assert_eq "" "$(calls)" "the server was not stopped"
  assert_missing "$T/tgt/mirror/sync/APPLIED" "nothing is recorded"
}

test_an_unreachable_source_leaves_the_server_alone() {
  pull_setup || return 0
  export SSH_SHIM_FAIL=1
  run_job tgt "$PULL_SH"
  assert_rc 69 "$RC" "exit 69 for an unavailable source"
  assert_eq "" "$(calls)" "the server was not stopped"
  assert_eq "tgt-region-0" "$(region r.0.0.mca)" "the mirror is untouched"
}

test_a_transfer_that_drops_midway_leaves_an_incomplete_cache_and_the_server_running() {
  pull_setup || return 0
  export SSH_SHIM_FAIL_AFTER=1
  run_job tgt "$PULL_SH"
  assert_rc 1 "$RC" "the pull fails"
  assert_contains "$OUT" "the server was not touched" "and says the server was left alone"
  assert_exists "$T/tgt/mirror/sync/cache/.INCOMPLETE" "the cache is marked incomplete"
  assert_eq "" "$(calls)" "the server was never stopped"
  unset SSH_SHIM_FAIL_AFTER
  rm -f "$SHIM_STATE/ssh_calls"
  run_job tgt "$PULL_SH"
  assert_rc 0 "$RC" "the next run completes from the cache"
  assert_eq "src-region-0" "$(region r.0.0.mca)" "and applies the snapshot"
}

test_a_server_that_does_not_come_up_is_rolled_back() {
  pull_setup || return 0
  # the first start never reaches "Done"; the start after the rollback does
  cat > "$T/tgt/start.sh" <<SH
#!/bin/bash
n=\$(cat "$T/tgt/starts" 2>/dev/null || echo 0); n=\$((n+1)); echo \$n > "$T/tgt/starts"
echo start >> "$T/tgt/calls"
touch "$SHIM_STATE/screen_running"
[ "\$n" -ge 2 ] && echo "[00:00:09] [Server thread/INFO]: Done (3.210s)! For help, type \"help\"" >> "$T/tgt/server/logs/latest.log"
exit 0
SH
  mirror_set "$T/tgt" MIRROR_START_TIMEOUT 2
  run_job tgt "$PULL_SH"
  assert_rc 1 "$RC" "the run fails"
  assert_contains "$OUT" "rolled back" "and says it rolled back"
  assert_eq "tgt-region-0" "$(region r.0.0.mca)" "the previous region folder is back"
  assert_eq "tgt-entities" "$(cat "$TW/minecraft/overworld/entities/r.0.0.mca")" "and the previous entities"
  assert_exists "$T/tgt/mirror/sync/failed" "the rejected data is kept for a look"
  assert_missing "$T/tgt/mirror/sync/APPLIED" "the snapshot is not recorded as applied"
}

# A run killed between the folder moves must not leave new chunks next to old
# entities: every folder that has a rollback copy goes back.
test_recover_puts_back_a_half_applied_swap_consistently() {
  pull_setup || return 0
  local sync="$T/tgt/mirror/sync" w="$TW/minecraft/overworld"
  mkdir -p "$sync/rollback/minecraft/overworld"
  # region/ was swapped (new live, old in rollback); entities and poi never were
  mv "$w/region" "$sync/rollback/minecraft/overworld/region"
  mkdir -p "$w/region"; echo "src-region-0" > "$w/region/r.0.0.mca"
  : > "$sync/SWAP_IN_PROGRESS"
  run_job tgt "$PULL_SH" --recover
  assert_rc 0 "$RC" "recovery succeeds"
  assert_eq "tgt-region-0" "$(region r.0.0.mca)" "the old region folder is back"
  assert_eq "tgt-entities" "$(cat "$w/entities/r.0.0.mca")" "next to the old entities"
  assert_eq "src-region-0" "$(cat "$sync"/failed/recover-*/minecraft/overworld/region/r.0.0.mca)" "the half-applied folder is kept for a look"
  assert_missing "$sync/SWAP_IN_PROGRESS" "the journal is cleared"
}

test_recover_restarts_a_server_the_sync_stopped() {
  pull_setup || return 0
  mkdir -p "$T/tgt/mirror/sync"
  : > "$T/tgt/mirror/sync/STOPPED_BY_SYNC"
  rm -f "$SHIM_STATE/screen_running"
  run_job tgt "$PULL_SH" --recover
  assert_rc 0 "$RC" "recovery succeeds"
  assert_eq "start " "$(calls)" "the server is started"
  assert_missing "$T/tgt/mirror/sync/STOPPED_BY_SYNC" "and the marker is cleared"
}

test_the_pull_refuses_a_mirror_that_is_off_or_a_target_without_a_world() {
  pull_setup || return 0
  rm -f "$T/tgt/server/world/level.dat"
  run_job tgt "$PULL_SH"
  assert_rc 78 "$RC" "no creative world yet is a config error"
  assert_contains "$OUT" "create the creative world first" "with the next step"
  mirror_set "$T/tgt" MIRROR_ENABLED false
  run_job tgt "$PULL_SH"
  assert_rc 78 "$RC" "a disabled mirror is refused"
}

# Extras and mods: the source offers folders and jars, the target takes only what
# its own config lists.
extras_setup() {
  pull_setup || return 1
  mirror_set "$T/tgt" MIRROR_KEEP_ROLLBACK true
  mirror_set "$T/src" MIRROR_EXTRAS "ec_player_profiles essentialcommands"
  mirror_set "$T/tgt" MIRROR_EXTRAS "ec_player_profiles"
  mkdir -p "$T/src/server/world/ec_player_profiles" "$T/src/server/world/essentialcommands" "$T/tgt/server/world/ec_player_profiles"
  echo "src-home" > "$T/src/server/world/ec_player_profiles/a.dat"
  echo "src-warps" > "$T/src/server/world/essentialcommands/world_data.dat"
  echo "tgt-home" > "$T/tgt/server/world/ec_player_profiles/b.dat"
  touch "$T/src/server/mods/essential_commands-0.42.jar" "$T/src/server/mods/sit!-1.2.6.4+26.3.jar"
  touch "$T/tgt/server/mods/fabricplots-1.0.2.jar"
  SCREEN_SHIM_SAVE_LOG="$T/src/server/logs/latest.log" run_job src "$EXPORT_SH"
  [[ "$RC" == 0 ]] || { echo "extras export failed: $OUT"; return 1; }
  rm -f "$T/tgt/calls"
}

test_extra_folders_are_exported_and_replace_only_the_listed_folder() {
  extras_setup || return 0
  local snap
  snap="$(snapshot_dir src)"
  assert_eq "src-home" "$(cat "$snap/_extras/ec_player_profiles/a.dat")" "the snapshot carries the folder"
  assert_contains "$(cat "$snap/MANIFEST")" "extras=ec_player_profiles essentialcommands" "and the manifest lists it"
  run_job tgt "$PULL_SH"
  assert_rc 0 "$RC" "pulled"
  assert_eq "src-home" "$(cat "$T/tgt/server/world/ec_player_profiles/a.dat")" "the target has the source's homes"
  assert_missing "$T/tgt/server/world/ec_player_profiles/b.dat" "its own profile folder was replaced"
  assert_eq "tgt-home" "$(cat "$T/tgt/mirror/sync/rollback/_extras/ec_player_profiles/b.dat")" "and is kept for a rollback"
  assert_missing "$T/tgt/server/world/essentialcommands" "a folder the target did not list is not taken"
}

test_an_extra_that_is_server_state_is_refused() {
  pull_setup || return 0
  mirror_set "$T/src" MIRROR_EXTRAS "players"
  SCREEN_SHIM_SAVE_LOG="$T/src/server/logs/latest.log" run_job src "$EXPORT_SH"
  assert_rc 78 "$RC" "the export refuses"
  assert_contains "$OUT" "MIRROR_EXTRAS" "and names the setting"
  mirror_set "$T/tgt" MIRROR_EXTRAS "../etc"
  run_job tgt "$PULL_SH"
  assert_rc 78 "$RC" "the pull refuses a path-like name"
}

test_the_mods_sync_runs_the_sources_mods_and_keeps_the_targets_own() {
  extras_setup || return 0
  mkdir -p "$T/tgt/server/mods/luckperms/json-storage/groups" "$T/tgt/server/mods/disabled"
  echo lp-rules > "$T/tgt/server/mods/luckperms/json-storage/groups/default.json"
  touch "$T/tgt/server/mods/disabled/old-mod.jar"
  mirror_set "$T/tgt" MIRROR_SYNC_MODS true
  run_job tgt "$PULL_SH"
  assert_rc 0 "$RC" "pulled"
  local m="$T/tgt/server/mods"
  assert_exists "$m/essential_commands-0.42.jar" "a source mod is installed"
  assert_exists "$m/lithium-1.0.jar" "a shared mod is there"
  assert_exists "$m/sit!-1.2.6.4+26.3.jar" "a file name with punctuation is fine"
  assert_missing "$m/c2me-fabric-1.0.jar" "an excluded mod (C2ME) is not taken, and the target's own copy is gone"
  assert_exists "$m/fabricplots-1.0.2.jar" "the target's own plot mod survives"
  assert_eq "lp-rules" "$(cat "$m/luckperms/json-storage/groups/default.json")" "a mod's data folder inside mods/ survives the swap"
  assert_exists "$m/disabled/old-mod.jar" "and so does mods/disabled"
  assert_exists "$T/tgt/mirror/sync/rollback/_mods/c2me-fabric-1.0.jar" "the old mods folder is kept for a rollback"
}

test_mod_data_written_until_the_server_stops_is_in_the_swapped_mods_folder() {
  extras_setup || return 0
  mkdir -p "$T/tgt/server/mods/luckperms"
  echo before-stop > "$T/tgt/server/mods/luckperms/groups.json"
  mirror_set "$T/tgt" MIRROR_SYNC_MODS true
  server_running
  # The server writes its permission data once more while it shuts down.
  echo "echo written-at-stop > '$T/tgt/server/mods/luckperms/groups.json'" >> "$T/tgt/stop.sh"
  run_job tgt "$PULL_SH"
  assert_rc 0 "$RC" "pulled"
  assert_contains "$(cat "$T/tgt/calls")" "stop" "the server was stopped for the swap"
  assert_eq "written-at-stop" "$(cat "$T/tgt/server/mods/luckperms/groups.json")" "the data folder holds what the server wrote last"
}

test_a_source_build_of_a_kept_mod_replaces_the_targets_instead_of_doubling_it() {
  extras_setup || return 0
  touch "$T/src/server/mods/fabricplots-1.0.3.jar"
  SCREEN_SHIM_SAVE_LOG="$T/src/server/logs/latest.log" run_job src "$EXPORT_SH"
  mirror_set "$T/tgt" MIRROR_SYNC_MODS true
  run_job tgt "$PULL_SH"
  assert_rc 0 "$RC" "pulled"
  assert_exists "$T/tgt/server/mods/fabricplots-1.0.3.jar" "the source's build is used"
  assert_missing "$T/tgt/server/mods/fabricplots-1.0.2.jar" "the target's older build is not kept next to it"
}

test_without_the_sync_option_the_mods_are_left_alone() {
  extras_setup || return 0
  run_job tgt "$PULL_SH"
  assert_rc 0 "$RC" "pulled"
  assert_exists "$T/tgt/server/mods/c2me-fabric-1.0.jar" "the target's mods are untouched"
  assert_missing "$T/tgt/server/mods/essential_commands-0.42.jar" "and the source's are not copied"
}

test_a_failed_start_puts_the_old_mods_and_folders_back() {
  extras_setup || return 0
  mirror_set "$T/tgt" MIRROR_SYNC_MODS true
  cat > "$T/tgt/start.sh" <<SH
#!/bin/bash
n=\$(cat "$T/tgt/starts" 2>/dev/null || echo 0); n=\$((n+1)); echo \$n > "$T/tgt/starts"
echo start >> "$T/tgt/calls"
touch "$SHIM_STATE/screen_running"
[ "\$n" -ge 2 ] && echo "[00:00:09] [Server thread/INFO]: Done (3.210s)! For help, type \"help\"" >> "$T/tgt/server/logs/latest.log"
exit 0
SH
  mirror_set "$T/tgt" MIRROR_START_TIMEOUT 2
  run_job tgt "$PULL_SH"
  assert_rc 1 "$RC" "the run fails"
  assert_exists "$T/tgt/server/mods/c2me-fabric-1.0.jar" "the old mods are back"
  assert_missing "$T/tgt/server/mods/essential_commands-0.42.jar" "the source's mods are out again"
  assert_eq "tgt-home" "$(cat "$T/tgt/server/world/ec_player_profiles/b.dat")" "the old homes are back"
}

test_a_mods_sync_names_the_worldgen_mods_it_leaves_out() {
  extras_setup || return 0
  mirror_set "$T/tgt" MIRROR_SYNC_MODS true
  run_job tgt "$PULL_SH"
  assert_rc 0 "$RC" "pulled"
  assert_contains "$OUT" "not installed here on purpose (c2me-fabric-1.0.jar)" "the excluded C2ME is reported"
}

test_the_parity_check_still_runs_when_the_snapshot_carries_no_mods() {
  pull_setup || return 0
  mirror_set "$T/src" MIRROR_EXPORT_MODS false
  SCREEN_SHIM_SAVE_LOG="$T/src/server/logs/latest.log" run_job src "$EXPORT_SH"
  rm -f "$T/tgt/server/mods/c2me-fabric-1.0.jar"
  mirror_set "$T/tgt" MIRROR_SYNC_MODS true
  run_job tgt "$PULL_SH"
  assert_rc 0 "$RC" "pulled"
  assert_contains "$OUT" "carries no mods" "the missing mods are reported"
  assert_contains "$OUT" "worldgen mods differ" "and the parity warning is not suppressed"
  assert_exists "$T/tgt/server/mods/lithium-1.0.jar" "the target's mods are untouched"
}

test_the_rollback_can_be_kept() {
  pull_setup || return 0
  mirror_set "$T/tgt" MIRROR_KEEP_ROLLBACK true
  run_job tgt "$PULL_SH"
  assert_rc 0 "$RC" "pulled"
  assert_eq "tgt-region-0" "$(cat "$T/tgt/mirror/sync/rollback/minecraft/overworld/region/r.0.0.mca")" "the previous folders are kept"
}

test_a_file_the_live_world_already_has_is_not_fetched_again() {
  pull_setup || return 0
  local snap live
  snap="$(snapshot_dir src)/minecraft/overworld/region/r.0.0.mca"
  live="$TW/minecraft/overworld/region/r.0.0.mca"
  # same size and time, different content: only a local copy can produce this
  tr 'a-z' 'A-Z' < "$snap" > "$live"
  touch -r "$snap" "$live"
  run_job tgt "$PULL_SH"
  assert_rc 0 "$RC" "pulled"
  assert_eq "SRC-REGION-0" "$(region r.0.0.mca)" "the unchanged file was taken from the live world"
  assert_eq "src-region-1" "$(region r.1.0.mca)" "the others came from the source"
}

test_the_space_check_uses_the_real_sizes_not_the_caps() {
  extras_setup || return 0
  mirror_set "$T/tgt" MIRROR_SYNC_MODS true
  mirror_set "$T/tgt" MIRROR_SPACE_MARGIN_MB 1
  mirror_set "$T/tgt" MIRROR_EXTRAS_MAX_MB 900000000
  mirror_set "$T/tgt" MIRROR_MODS_MAX_MB 900000000
  mirror_set "$T/tgt" MIRROR_TRANSFER_SLACK_MB 1
  run_job tgt "$PULL_SH" --dry-run
  assert_rc 0 "$RC" "huge caps do not make a small pull look too big"
}

# mv that refuses every move into a destination containing MV_FAIL.
mv_shim() {
  cat > "$T/bin/mv" <<'SH'
#!/bin/bash
if [[ -n "${MV_FAIL:-}" && "${*: -1}" == *"$MV_FAIL"* ]]; then
  echo "mv: cannot move to '${*: -1}': Input/output error" >&2
  exit 1
fi
exec /bin/mv "$@"
SH
  chmod +x "$T/bin/mv"
}

# A swap killed after the region folder was replaced, with the server stopped by it.
half_applied_swap() {
  local sync="$T/tgt/mirror/sync" w="$TW/minecraft/overworld"
  mkdir -p "$sync/rollback/minecraft/overworld"
  mv "$w/region" "$sync/rollback/minecraft/overworld/region"
  mkdir -p "$w/region"; echo "src-region-0" > "$w/region/r.0.0.mca"
  : > "$sync/SWAP_IN_PROGRESS"
}

# start.sh whose first start never reaches "Done"; later ones do.
first_start_fails() {
  cat > "$T/tgt/start.sh" <<SH
#!/bin/bash
n=\$(cat "$T/tgt/starts" 2>/dev/null || echo 0); n=\$((n+1)); echo \$n > "$T/tgt/starts"
echo start >> "$T/tgt/calls"
touch "$SHIM_STATE/screen_running"
[ "\$n" -ge 2 ] && echo "[00:00:09] [Server thread/INFO]: Done (3.210s)! For help, type \"help\"" >> "$T/tgt/server/logs/latest.log"
exit 0
SH
  mirror_set "$T/tgt" MIRROR_START_TIMEOUT 2
}

test_a_second_recovery_gets_its_own_folder_and_restores_everything() {
  pull_setup || return 0
  local sync="$T/tgt/mirror/sync"
  mkdir -p "$sync/failed/recover/minecraft/overworld/region" "$sync/failed/recover/_mods" "$sync/rollback/_mods"
  echo earlier > "$sync/failed/recover/minecraft/overworld/region/r.0.0.mca"
  touch "$sync/failed/recover/_mods/earlier.jar" "$sync/rollback/_mods/previous.jar"
  half_applied_swap
  run_job tgt "$PULL_SH" --recover
  assert_rc 0 "$RC" "recovery succeeds"
  assert_eq "tgt-region-0" "$(region r.0.0.mca)" "the old region folder is back"
  assert_exists "$T/tgt/server/mods/previous.jar" "and the old mods folder"
  assert_eq "earlier" "$(cat "$sync/failed/recover/minecraft/overworld/region/r.0.0.mca")" "the earlier recovery is untouched"
  assert_eq "src-region-0" "$(cat "$sync"/failed/recover-*/minecraft/overworld/region/r.0.0.mca)" "this one has its own folder"
  assert_missing "$sync/SWAP_IN_PROGRESS" "the journal is cleared"
}

test_a_recovery_that_cannot_move_keeps_the_journal_and_the_server_stopped() {
  pull_setup || return 0
  local sync="$T/tgt/mirror/sync"
  half_applied_swap
  : > "$sync/STOPPED_BY_SYNC"
  rm -f "$SHIM_STATE/screen_running"
  mv_shim
  MV_FAIL=/failed/ run_job tgt "$PULL_SH"
  assert_nonzero "$RC" "the run fails"
  assert_exists "$sync/SWAP_IN_PROGRESS" "the journal is kept"
  assert_eq "" "$(calls)" "the server is not started"
  assert_eq "tgt-region-0" "$(cat "$sync/rollback/minecraft/overworld/region/r.0.0.mca")" "the previous folder is still there"
  assert_contains "$OUT" "--recover" "and the output says how to repair"
  run_job tgt "$PULL_SH" --recover
  assert_rc 0 "$RC" "once the cause is gone the recovery finishes"
  assert_eq "tgt-region-0" "$(region r.0.0.mca)" "with the old folder back"
  assert_eq "start " "$(calls)" "and the server started"
}

test_a_rollback_of_a_snapshot_rejected_before_uses_another_folder() {
  pull_setup || return 0
  local sync="$T/tgt/mirror/sync" stamp
  stamp="$(mirror_manifest_get snapshot "$T/src/mirror/export/LATEST")"
  mkdir -p "$sync/failed/$stamp/minecraft/overworld/region"
  echo earlier > "$sync/failed/$stamp/minecraft/overworld/region/r.0.0.mca"
  first_start_fails
  run_job tgt "$PULL_SH"
  assert_rc 1 "$RC" "the run fails"
  assert_contains "$OUT" "was rejected and rolled back" "the rollback completes"
  assert_eq "tgt-region-0" "$(region r.0.0.mca)" "the previous region folder is back"
  assert_eq "earlier" "$(cat "$sync/failed/$stamp/minecraft/overworld/region/r.0.0.mca")" "the earlier rejected data is untouched"
  assert_eq "src-region-0" "$(cat "$sync/failed/$stamp"-*/minecraft/overworld/region/r.0.0.mca)" "the new one is next to it"
}

test_a_rollback_that_cannot_move_keeps_the_journal_and_the_server_stopped() {
  pull_setup || return 0
  first_start_fails
  mv_shim
  MV_FAIL=/failed/ run_job tgt "$PULL_SH"
  assert_rc 1 "$RC" "the run fails"
  assert_exists "$T/tgt/mirror/sync/SWAP_IN_PROGRESS" "the journal is kept"
  assert_eq "stop start stop " "$(calls)" "the server is not started on a half restored world"
}

test_a_rollback_does_not_move_folders_under_a_server_that_did_not_stop() {
  pull_setup || return 0
  first_start_fails
  # the first stop works, the one before the rollback does nothing
  cat > "$T/tgt/stop.sh" <<SH
#!/bin/bash
echo stop >> "$T/tgt/calls"
[ -e "$T/tgt/starts" ] || rm -f "$SHIM_STATE/screen_running"
SH
  mirror_set "$T/tgt" MIRROR_STOP_TIMEOUT 4
  run_job tgt "$PULL_SH"
  assert_rc 1 "$RC" "the run fails"
  assert_contains "$OUT" "still running" "and says why"
  assert_eq "src-region-0" "$(region r.0.0.mca)" "nothing was swapped under the running server"
  assert_eq "tgt-region-0" "$(cat "$T/tgt/mirror/sync/rollback/minecraft/overworld/region/r.0.0.mca")" "the previous folders are kept"
  assert_missing "$T/tgt/mirror/sync/STOPPED_BY_SYNC" "a later stop by the admin is not undone"
}

test_a_failed_stop_does_not_leave_a_marker_that_restarts_the_server_later() {
  pull_setup || return 0
  printf '#!/bin/bash\nexit 1\n' > "$T/tgt/stop.sh"
  run_job tgt "$PULL_SH"
  assert_rc 1 "$RC" "the run fails"
  assert_missing "$T/tgt/mirror/sync/STOPPED_BY_SYNC" "the server stayed up, so there is nothing to restart"
  rm -f "$SHIM_STATE/screen_running"
  run_job tgt "$PULL_SH" --recover
  assert_eq "" "$(calls)" "a server the admin stopped stays stopped"
}

test_old_rejected_snapshots_are_pruned_even_when_the_run_fails() {
  pull_setup || return 0
  local failed="$T/tgt/mirror/sync/failed" n
  for n in 1 2 3 4; do mkdir -p "$failed/r$n"; touch -d "$((5 - n)) hours ago" "$failed/r$n"; done
  export SSH_SHIM_FAIL=1
  run_job tgt "$PULL_SH"
  assert_rc 69 "$RC" "the source is unreachable"
  assert_eq "r3 r4 " "$(ls "$failed" | tr '\n' ' ')" "only the two newest are kept"
  touch -d '9 days ago' "$failed/r3"
  run_job tgt "$PULL_SH"
  assert_eq "r4 " "$(ls "$failed" | tr '\n' ' ')" "one older than 7 days goes too"
}

test_the_pull_job_refuses_an_unknown_argument_and_a_missing_value() {
  pull_setup || return 0
  run_job tgt "$PULL_SH" --dryrun
  assert_rc 64 "$RC" "a usage error"
  assert_contains "$OUT" "--dryrun" "names the argument"
  assert_contains "$OUT" "pull.sh --help" "and points to the help"
  assert_eq "" "$(calls)" "the server was not touched"
  OUT="$(bash "$PULL_SH" --scripts-dir 2>&1)"; RC=$?
  assert_rc 64 "$RC" "a missing value is a usage error too"
  assert_contains "$OUT" "--scripts-dir needs a value" "and is named"
}

run_tests
