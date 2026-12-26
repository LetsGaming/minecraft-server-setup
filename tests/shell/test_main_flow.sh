#!/bin/bash
# main.sh stage order. PATH is a temp shim dir plus /usr/bin, so node counts as present only when shimmed.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
source "$HERE/lib/assert.sh"

setup() {
  T="$(mktemp -d)"
  trap 'rm -rf "$T"' EXIT
  mkdir -p "$T/repo" "$T/bin" "$T/home"
  cp "$REPO/main.sh" "$REPO/variables.example.json" "$T/repo/"
  cp -R "$REPO/src" "$T/repo/src"
  export SHIM_LOG="$T/shim.log"; : > "$SHIM_LOG"
  printf '#!/bin/bash\n[ "$1" = -v ] && exit 0\nexec "$@"\n' > "$T/bin/sudo"
  printf '#!/bin/bash\necho "apt $*" >> "$SHIM_LOG"\n[ "$1" = update ] && exit 0\nexit 100\n' > "$T/bin/apt"
  local tool
  for tool in curl screen unzip cron jq rsync zstd setfacl ss npm; do
    printf '#!/bin/bash
exit 0
' > "$T/bin/$tool"
  done
  printf '#!/bin/bash
printf "nodejs:\n  Candidate: 12.22.9\n"
' > "$T/bin/apt-cache"
  printf '#!/bin/bash
exit 127
' > "$T/bin/node"
  printf '#!/bin/bash\nexit 0\n' > "$T/bin/apt-get"
  for tool in systemctl service; do
    printf '#!/bin/bash\necho "${0##*/} $*" >> "$SHIM_LOG"\nexit 0\n' > "$T/bin/$tool"
  done
  chmod +x "$T/bin"/*
  mkdir -p "$T/systemd"
  printf 'ID=ubuntu\nID_LIKE=debian\n' > "$T/os-release"
  export MC_SETUP_SYSTEMD_DIR="$T/systemd" MC_SETUP_OS_RELEASE="$T/os-release"
}

run_main() { # args...; prints output then rc=<n>
  local out rc=0
  out="$(cd "$T/repo" && HOME="$T/home" PATH="$T/bin:/usr/bin:/bin" bash main.sh "$@" < /dev/null 2>&1)" || rc=$?
  echo "$out"
  echo "rc=$rc"
}

test_no_node_on_path_gives_clear_message() {
  setup; cp "$T/repo/variables.example.json" "$T/repo/variables.json"
  local out
  out="$(run_main)"
  assert_contains "$out" "Node" "names Node"
  assert_not_contains "$out" "variables.json is missing or invalid" "does not blame the config"
  assert_contains "$out" "rc=1" "stops"
}

test_power_route_missing_config_still_creates_and_exits() {
  setup
  local out
  out="$(run_main)"
  assert_contains "$out" "rc=1" "exits 1"
  assert_exists "$T/repo/variables.json" "created from the example"
  assert_not_logged "apt" "nothing is installed first"
}

test_existing_flags_still_parse() {
  setup
  local out
  out="$(run_main --default --guided --allow-nodesource --help)"
  assert_contains "$out" "--allow-nodesource" "new flags are listed"
  assert_contains "$out" "--default" "new flags are listed"
  assert_contains "$out" "--guided" "new flags are listed"
  out="$(
    eval "$(sed -n '/^declare -A ARG_OPTS=(/,/^)/p' "$REPO/main.sh")"
    source "$REPO/src/common/args.sh"
    parse_args --default --guided --allow-nodesource --check --dry-run --verbose --no-start --no-service --no-backup --agree-eula --api-server --modpack --y
    echo "$DEFAULT_ROUTE $GUIDED_ROUTE $ALLOW_NODESOURCE $CHECK_ONLY $DRY_RUN $VERBOSE $NO_START $NO_SERVICE $NO_BACKUP $EULA $SETUP_API_SERVER $MODPACK $ACCEPT_ALL"
  )"
  assert_eq "true true true true true true true true true true true true true" "$out" "every flag sets its variable"
}

test_guided_route_reaches_the_wizard_after_prerequisites() {
  setup
  printf '#!/bin/bash
[ "$1" = -v ] && { echo v20.1.0; exit 0; }
exit 1
' > "$T/bin/node"; chmod +x "$T/bin/node"
  local out
  out="$(MC_SETUP_FORCE_TTY=1 run_main --guided --dry-run)"
  assert_contains "$out" "check your internet connection" "wizard runs and stops before any change"
  assert_contains "$out" "rc=1" "exits 1"
  assert_missing "$T/repo/variables.json" "no config written"
}

test_accept_all_with_the_api_server_flag_runs_setup_to_the_end() {
  setup
  local node_bin
  node_bin="$(command -v node || true)"
  if [[ -z "$node_bin" ]]; then skip "--y --api-server" "node is not installed"; return 0; fi
  ln -sf "$node_bin" "$T/bin/node"
  cp "$T/repo/variables.example.json" "$T/repo/variables.json"
  local out
  out="$(run_main --y --api-server --dry-run)"
  assert_contains "$out" "rc=0" "setup does not stop"
  assert_contains "$out" "Setting up minecraft-bot API wrapper service" "the wrapper step is reached"
}

# Prints the output of a main.sh run that must stop at the platform check.
assert_platform_refused() { # label
  local out
  out="$(run_main --default --agree-eula)"
  assert_contains "$out" "rc=1" "$1: exits 1"
  assert_contains "$out" "supports Debian and Ubuntu." "$1: says what is supported"
  assert_contains "$out" "Nothing was changed" "$1: says nothing changed"
  assert_not_logged "apt" "$1: nothing is installed"
  assert_missing "$T/repo/variables.json" "$1: nothing written"
  PLATFORM_OUT="$out"
}

test_platform_without_apt_is_refused() {
  setup
  if PATH="/usr/bin:/bin" command -v apt-get > /dev/null 2>&1; then
    skip "missing apt-get" "this host has a real apt-get on the base PATH"
    return 0
  fi
  rm -f "$T/bin/apt-get"
  assert_platform_refused "no apt"
  assert_contains "$PLATFORM_OUT" "apt-get" "names the missing package manager"
}

# A power-route setup that goes to the end, with the config from the example.
ready_config() {
  local node_bin
  node_bin="$(command -v node || true)"
  [[ -n "$node_bin" ]] || return 1
  ln -sf "$node_bin" "$T/bin/node"
  cp "$T/repo/variables.example.json" "$T/repo/variables.json"
}

test_host_without_systemd_is_set_up_without_a_service() {
  setup
  ready_config || { skip "no systemd" "node is not installed"; return 0; }
  sed -i '/"RESTART_SCHEDULE"/,/}/ s/"ENABLED": false/"ENABLED": true/' "$T/repo/variables.json"
  export MC_SETUP_SYSTEMD_DIR="$T/no-systemd"
  local out
  out="$(run_main --y --api-server --dry-run)"
  assert_contains "$out" "rc=0" "setup runs to the end"
  assert_contains "$out" "NOTICE: systemd is not running" "the host is marked"
  assert_not_contains "$out" "create_service.sh" "no service is created"
  assert_contains "$out" "Skipping systemd service creation: systemd is not running" "and says so"
  assert_contains "$out" "create_backup_job.sh" "the backup job is still created"
  assert_not_contains "$out" "create_api_server_service.js" "the wrapper needs systemd and is skipped"
  assert_contains "$out" "manage.sh start, stop and restart" "names what does not work"
  assert_not_contains "$out" "create_restart_job.sh" "no restart job that could only warn players and fail"
  assert_contains "$out" "screen -S" "says how to start the server"
  assert_contains "$out" "sudo service cron start" "says what the scheduled jobs need"
}

test_host_without_systemd_uses_cron_and_asks_nothing_about_a_service() {
  setup
  ready_config || { skip "no systemd" "node is not installed"; return 0; }
  export MC_SETUP_SYSTEMD_DIR="$T/no-systemd"
  cat >> "$T/repo/src/common/setup.sh" <<'EOF'
run_server_setup() { :; }
run_optional_setup() { echo "PROBE NO_SERVICE=$NO_SERVICE USABLE=$(bash -c 'echo "${SYSTEMD_USABLE:-unset}"')"; }
run_server_cleanup() { :; }
maybe_start_server() { :; }
EOF
  cat >> "$T/repo/src/common/rollback.sh" <<'EOF'
snapshot_setup_state() { :; }
EOF
  local out
  out="$(run_main)"
  assert_contains "$out" "PROBE NO_SERVICE=true USABLE=false" "no service, and the job scripts use cron"
  assert_not_contains "$out" "Do you want a systemd service" "the service is not offered"
  out="$(run_main --y)"
  assert_contains "$out" "PROBE NO_SERVICE=true" "--y does not switch the service back on"
  export MC_SETUP_SYSTEMD_DIR="$T/systemd"
  out="$(run_main --y)"
  assert_contains "$out" "PROBE NO_SERVICE=false USABLE=unset" "a systemd host is unchanged"
  assert_not_contains "$out" "systemd is not running" "and gets no notice"
}

test_start_server_without_a_service_runs_in_the_instance_folder() {
  setup
  local dir="$T/home/mc/instances/surv"
  mkdir -p "$dir"; : > "$dir/start.sh"
  printf '#!/bin/bash\nwhile [[ "$1" == -* ]]; do shift 2; done\nexec "$@"\n' > "$T/bin/sudo"
  printf '#!/bin/bash\nif [ "$1" = -list ]; then echo "  1.surv  (Detached)"; else echo "cwd=$PWD" >> "$SHIM_LOG"; fi\n' > "$T/bin/screen"
  local out rc=0
  out="$(cd "$T" && PATH="$T/bin:/usr/bin:/bin" MAIN_DIR="$T/home" TARGET_DIR_NAME=mc INSTANCE_NAME=surv NO_SERVICE=true USER=tester bash "$T/repo/src/setup/management/start_server.sh" 2>&1)" || rc=$?
  assert_rc 0 "$rc" "started"
  assert_logged "cwd=$dir" "the server finds its jar and files"
}

test_help_needs_no_sudo_and_lists_flags_in_a_fixed_order() {
  setup
  printf '#!/bin/bash\necho "sudo $*" >> "$SHIM_LOG"\nexit 1\n' > "$T/bin/sudo"
  local out order
  out="$(run_main --help)"
  assert_contains "$out" "rc=0" "help works without sudo"
  assert_not_logged "sudo" "sudo is not called"
  order="$(grep -o '^  --[a-z-]*' <<< "$out" | tr -d ' ' | tr '\n' ' ')"
  assert_eq "--default --guided --y --check --dry-run --verbose --agree-eula --no-start --no-service --no-backup --instance-name --modpack --api-server --allow-nodesource --mirror-source --mirror-target --mirror-remote --mirror-seed --mirror-no-permissions " "$order" "declared order"
  assert_eq "1" "$(grep '^  --' <<< "$out" | awk '{ match($0, /^  --[a-z-]+ +/); print RLENGTH }' | sort -u | wc -l | tr -d ' ')" "descriptions start in one column"
}

test_interrupt_rolls_back_once() {
  setup
  ready_config || { skip "Ctrl-C" "node is not installed"; return 0; }
  cat >> "$T/repo/src/common/setup.sh" <<'EOF'
run_server_setup() { kill -INT $$; sleep 1; }
EOF
  cat >> "$T/repo/src/common/rollback.sh" <<'EOF'
snapshot_setup_state() { :; }
run_rollback() { echo "ROLLBACK RUN"; }
EOF
  local out
  out="$(run_main --y)"
  assert_contains "$out" "rc=130" "exits 130"
  assert_eq "1" "$(grep -c "ROLLBACK RUN" <<< "$out")" "the rollback runs once"
}

test_check_mode_looks_for_the_configured_manager_unit() {
  setup
  ready_config || { skip "--check" "node is not installed"; return 0; }
  local target
  target="$(jq -r .TARGET_DIR_NAME "$T/repo/variables.json")"
  run_main --check > /dev/null
  assert_logged "systemctl list-unit-files $target-manager.service" "the unit is named after the target folder"
}

test_wizard_stops_before_anything_is_installed() {
  setup
  printf '{}\n' > "$T/repo/variables.json"
  local out
  out="$(run_main --default --agree-eula)"
  assert_contains "$out" "variables.json already exists" "an existing config stops the run"
  assert_contains "$out" "rc=1" "exits 1"
  assert_not_logged "apt" "nothing was installed for it"
  rm -f "$T/repo/variables.json"
  printf '#!/bin/bash\necho "Filesystem 1024-blocks Used Available Capacity Mounted"\necho "x 9 8 1048576 90%% /"\n' > "$T/bin/df"
  chmod +x "$T/bin/df"
  out="$(run_main --default --agree-eula)"
  assert_contains "$out" "Only 1 GB is free" "too little disk stops the run"
  assert_contains "$out" "Nothing was changed" "and nothing was"
  assert_not_logged "apt" "nothing was installed for it"
}

test_platform_non_debian_is_refused() {
  setup
  printf 'ID=fedora
ID_LIKE="rhel centos"
' > "$T/os-release"
  assert_platform_refused "fedora"
  assert_contains "$PLATFORM_OUT" "Debian-family" "names the missing OS family"
}

test_platform_debian_derivative_is_accepted() {
  setup
  printf 'ID=linuxmint
ID_LIKE="ubuntu debian"
' > "$T/os-release"
  local out
  out="$(run_main --default --agree-eula)"
  assert_not_contains "$out" "supports Debian and Ubuntu" "derivative passes the platform check"
}

run_tests
