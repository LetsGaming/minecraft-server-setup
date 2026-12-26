#!/bin/bash
# shellcheck source=src/scripts/common/out.sh
source "$(dirname "${BASH_SOURCE[0]}")/../scripts/common/out.sh"
# shellcheck source=src/common/config.sh
source "$(dirname "${BASH_SOURCE[0]}")/config.sh"

# ── Globals shared by setup.sh, api_setup.sh, mirror_setup.sh, preflight.sh and rollback.sh ──
# Set by env.sh (set_environment), read by all five: SCRIPT_DIR, MAIN_DIR.
# Set by resolve_instance_vars (setup.sh), read by all five: INSTANCE_NAME, TARGET_DIR_NAME.
# Set by main.sh (flags, prompts, wizard):
#   read by setup.sh: MODPACK, NO_SERVICE, NO_BACKUP, EULA, SETUP_API_SERVER
#   read by preflight.sh: MODPACK
#   read by mirror_setup.sh: MIRROR_SOURCE, MIRROR_TARGET, MIRROR_NO_PERMISSIONS
# Set by main.sh, and by mirror_setup.sh when a mirror target is not ready; read
#   by maybe_start_server (setup.sh): NO_START.
# Set by checks.sh, read by setup.sh: HOST_HAS_SYSTEMD, SYSTEMD_USABLE.
# Set by rollback.sh (snapshot_setup_state), read by run_rollback:
#   _ROLLBACK_ARMED, _PRE_BASE_EXISTED, _PRE_PATH_EXISTED, _PRE_UNIT_EXISTED, _PRE_CRONTAB_EXISTED.
# Set by rollback.sh, read by run_rollback, and by run_cleanup (setup.sh) which
#   deletes both copies and empties the variables: _PRE_CRONTAB_FILE, _PRE_API_CONFIG_COPY.
#   The second is a copy of the shared wrapper's config, which a run for a new
#   instance adds itself to.
_ROLLBACK_ARMED=false
_PRE_BASE_EXISTED=false
declare -A _PRE_PATH_EXISTED=()
declare -A _PRE_UNIT_EXISTED=()
_PRE_CRONTAB_FILE=""
_PRE_CRONTAB_EXISTED=false
_PRE_API_CONFIG_COPY=""

# Validate variables.json once, up front, and export the two fields the setup
# steps need (INSTANCE_NAME, TARGET_DIR_NAME). Previously the first call to
# loadVariables() happened implicitly inside create_directories.js; now that the
# early steps are bash, we resolve + validate here instead. loadVariables()
# throws on an invalid config, so a bad variables.json fails fast here rather
# than after downloading a whole modpack.

resolve_instance_vars() {
  # Already resolved (e.g. both setup flows share run_setup_startup)
  if [[ -n "$INSTANCE_NAME" && -n "$TARGET_DIR_NAME" ]]; then
    return 0
  fi

  local out
  if ! out=$(node -e '
      const v = require(process.env.SCRIPT_DIR + "/src/setup/common/loadVariables")();
      process.stdout.write((v.INSTANCE_NAME || "") + "\n" + (v.TARGET_DIR_NAME || ""));
    ' 2>/dev/null); then
    error "variables.json is missing or invalid."
    error "Run 'bash main.sh --check' to see the exact problem."
    exit 1
  fi

  INSTANCE_NAME="$(printf '%s\n' "$out" | sed -n '1p')"
  TARGET_DIR_NAME="$(printf '%s\n' "$out" | sed -n '2p')"

  if [[ -z "$INSTANCE_NAME" || -z "$TARGET_DIR_NAME" ]]; then
    error "Could not read INSTANCE_NAME / TARGET_DIR_NAME from variables.json."
    exit 1
  fi

  export INSTANCE_NAME TARGET_DIR_NAME
}

run_modpack_setup() {
  run_setup_startup
  
  log "Downloading modpack..."
  run_or_echo "node \"$SCRIPT_DIR/src/setup/download/download_modpack.js\""

  log "Downloading additional mods..."
  run_or_echo "node \"$SCRIPT_DIR/src/setup/download/download_mods.js\""

  # Before the setup steps: a server pack may ship server.properties and
  # variables.txt, and the configured values are written on top of them.
  log "Unpacking modpack..."
  run_or_echo "bash \"$SCRIPT_DIR/src/setup/structure/unpack_modpack.sh\""

  run_setup_steps
}

run_vanilla_setup() {
  run_setup_startup

  log "Downloading Jabba..."
  run_or_echo "bash \"$SCRIPT_DIR/src/vanilla/download/install_jabba.sh\""

  log "Installing Java..."
  run_or_echo "node \"$SCRIPT_DIR/src/vanilla/download/install_java.js\""

  log "Downloading server jar..."
  run_or_echo "node \"$SCRIPT_DIR/src/vanilla/download/download_server.js\""

  run_setup_steps

  log "Setting additional variables..."
  run_or_echo "node \"$SCRIPT_DIR/src/vanilla/variables/set_vanilla_server_variables.js\""

  log "Moving server files..."
  run_or_echo "bash \"$SCRIPT_DIR/src/vanilla/structure/move_files.sh\""
}

run_server_setup() {
  if [ "$MODPACK" = true ]; then run_modpack_setup; else run_vanilla_setup; fi
}

run_post_mod_config() {
  local instance_dir="$MAIN_DIR/$TARGET_DIR_NAME/instances/$INSTANCE_NAME" jar found=false globs
  globs=$(shopt -p nullglob nocaseglob || true)
  shopt -s nullglob nocaseglob
  for jar in "$instance_dir"/mods/*xaero*minimap*.jar "$instance_dir"/mods/*xaero*world*map*.jar; do
    [[ -f "$jar" ]] && found=true
  done
  eval "$globs"
  [[ "$found" = true ]] || return 0

  log "Patching Xaero config keys..."
  if ! run_or_echo "bash \"$SCRIPT_DIR/src/scripts/misc/xaero_config.sh\" apply \"$instance_dir\""; then
    warn "Could not patch the Xaero config keys; run 'xaero_config.sh check' on the instance later."
  fi
}

run_server_cleanup() {
  if [ "$MODPACK" = true ]; then run_modpack_cleanup; else run_vanilla_cleanup; fi
}

run_setup_startup() {
  resolve_instance_vars

  log "Downloading required packages..."
  run_or_echo "bash \"$SCRIPT_DIR/src/setup/download/download_packages.sh\""


  log "Creating server directory structure..."
  run_or_echo "bash \"$SCRIPT_DIR/src/setup/structure/create_directories.sh\""
}

run_setup_steps() {
  log "Setting variables..."
  run_or_echo "node \"$SCRIPT_DIR/src/setup/variables/set_common_variables.js\""
  run_or_echo "node \"$SCRIPT_DIR/src/setup/variables/set_update_variables.js\""
  run_or_echo "node \"$SCRIPT_DIR/src/setup/variables/set_server_variables.js\""

  log "Setting server.properties..."
  run_or_echo "node \"$SCRIPT_DIR/src/setup/variables/set_server_properties.js\""

  log "Copying startup scripts..."
  run_or_echo "bash \"$SCRIPT_DIR/src/setup/structure/copy_scripts.sh\""
}

run_optional_setup() {
  if [ "${HOST_HAS_SYSTEMD:-true}" != true ]; then
    warn "Skipping systemd service creation: systemd is not running on this computer."
  elif [ "$NO_SERVICE" = false ]; then
    log "Creating systemd service..."
    run_or_echo "bash \"$SCRIPT_DIR/src/setup/management/create_service.sh\""
  else
    warn "Skipping systemd service creation (--no-service)."
  fi

  if [ "$NO_BACKUP" = false ]; then
    log "Creating backup job..."
    run_or_echo "bash \"$SCRIPT_DIR/src/setup/management/create_backup_job.sh\""
  else
    warn "Skipping backup job creation (--no-backup)."
  fi

  if [ "$EULA" = true ]; then
    log "EULA accepted. Applying configuration..."
    run_or_echo "bash \"$SCRIPT_DIR/src/setup/management/agree_eula.sh\""
  else
    warn "EULA not accepted. Please do so before launching the server."
  fi

  # --y skips the prompt, so ENABLED in variables.json is re-checked here.
  if [ "$SETUP_API_SERVER" = true ] || api_server_enabled_in_config; then
    if [ "${HOST_HAS_SYSTEMD:-true}" != true ]; then
      warn "Skipping API wrapper setup: it runs as a systemd service, and systemd is not running on this computer."
    else
      log "Setting up minecraft-bot API wrapper service..."
      setup_api_wrapper
    fi
  else
    warn "Skipping API wrapper setup (use --api-server or set API_SERVER.ENABLED=true)."
  fi

  # Setup restart cron if enabled
  local restart_enabled
  local -a CONFIG
  read_config RESTART_SCHEDULE.ENABLED
  restart_enabled="${CONFIG[0]}"
  if [ "$restart_enabled" = "true" ] && [ "${SYSTEMD_USABLE:-}" = false ]; then
    warn "Skipping the scheduled restart: smart_restart.sh needs systemd to restart the server."
  elif [ "$restart_enabled" = "true" ]; then
    log "Setting up scheduled restart cron..."
    run_or_echo "bash \"$SCRIPT_DIR/src/setup/management/create_restart_job.sh\""
  fi
}

run_modpack_cleanup() {
  log "Cleaning up temporary files..."
  run_or_echo "sudo rm -rf \"$SCRIPT_DIR/temp\""
  run_or_echo "sudo rm -rf \"$SCRIPT_DIR/src/setup/download/temp\""
  run_cleanup
}

run_vanilla_cleanup() {
  log "Cleaning up temporary files..."
  run_or_echo "sudo rm -rf \"$SCRIPT_DIR/temp\""
  run_or_echo "sudo rm -rf \"$SCRIPT_DIR/src/vanilla/temp\""
  run_cleanup
}

run_cleanup() {
  # These files are written into the source tree during setup and contain
  # secrets (RCON password, API key, CurseForge key). They have already been
  # copied into the deployed instance dir, so remove the source-tree copies on
  # the success path too; previously only run_rollback removed variables.txt,
  # leaving secrets in the working tree after a successful run.
  run_or_echo "sudo rm -f \"$SCRIPT_DIR/src/scripts/common/variables.txt\""
  run_or_echo "sudo rm -rf \"$SCRIPT_DIR/src/scripts/common/downloaded_versions.json\""
  run_or_echo "sudo rm -rf \"$SCRIPT_DIR/src/scripts/common/curseforge.txt\""

  # The rollback snapshots (a crontab copy and a copy of the wrapper's config,
  # which holds its API key) have no use once setup succeeded.
  local snapshot
  for snapshot in "$_PRE_CRONTAB_FILE" "$_PRE_API_CONFIG_COPY"; do
    if [[ -n "$snapshot" ]]; then rm -f -- "$snapshot"; fi
  done
  _PRE_CRONTAB_FILE=""
  _PRE_API_CONFIG_COPY=""
}

# How to start this instance by hand. Without a service, the management start.sh
# (which calls systemctl) does not apply.
_print_start_commands() { # instance target-dir
  local base="$MAIN_DIR/$2"
  if [ "$NO_SERVICE" = true ]; then
    echo "  cd $base/instances/$1 && screen -S $1 -dm bash start.sh"
    echo "Attach to its console with:"
    echo "  screen -r $1"
  else
    echo "  bash $base/scripts/$1/start.sh"
    echo "Or use the systemd service with:"
    echo "  sudo systemctl start $1.service"
  fi
}

maybe_start_server() {
  # Read instance/target names from variables.json for display purposes
  local instance_name target_dir
  local -a CONFIG
  if ! read_config INSTANCE_NAME TARGET_DIR_NAME; then
    error "Could not read INSTANCE_NAME / TARGET_DIR_NAME from variables.json."
    exit 1
  fi
  instance_name="${CONFIG[0]}"
  target_dir="${CONFIG[1]}"

  # An earlier run, or the admin, may have accepted it in eula.txt already.
  local eula_file="$MAIN_DIR/$target_dir/instances/$instance_name/eula.txt" accepted=false
  if [ "$EULA" = true ] || grep -qi '^eula=true' "$eula_file" 2> /dev/null; then accepted=true; fi

  if [ "$accepted" != true ]; then
    echo
    warn "The server was not started: the Minecraft EULA (https://aka.ms/MinecraftEULA) is not accepted."
    echo "To accept it, set eula=true in $eula_file,"
    echo "or run the setup again: bash $SCRIPT_DIR/main.sh --agree-eula"
    echo "Then start the server with:"
    _print_start_commands "$instance_name" "$target_dir"
  elif [ "$NO_START" = false ]; then
    if sudo -v &>/dev/null; then
      log "Starting the server..."
      if ! run_or_echo "NO_SERVICE=\"$NO_SERVICE\" bash \"$SCRIPT_DIR/src/setup/management/start_server.sh\""; then
        warn "The server did not start (see above). Setup itself finished."
      fi
    else
      error "Insufficient sudo privileges to start the server."
      exit 1
    fi
  else
    log "Server will not be started (--no-start)."
    echo "You can start it manually with:"
    _print_start_commands "$instance_name" "$target_dir"
  fi
}

# Printed at the end of a setup on a host where systemd is not running.
print_no_systemd_notice() {
  resolve_instance_vars
  echo
  warn "systemd is not running on this computer, so no service was created."
  echo "These do not work here, because they use systemctl:"
  echo "  start.sh, shutdown.sh, restart.sh, smart_restart.sh, rollback.sh"
  echo "  manage.sh start, stop and restart"
  echo "  restores and updates cannot stop or start the server themselves"
  echo "  the scheduled restart (no job is created for it)"
  echo "Start the server with:"
  NO_SERVICE=true _print_start_commands "$INSTANCE_NAME" "$TARGET_DIR_NAME"
  echo "To stop it, type stop in that console. If start.sh then announces a restart, press Ctrl+C."
  echo "The server does not start by itself after a reboot."
  echo "The backup job is a cron job and runs only while cron runs. A container or"
  echo "WSL may not start cron by itself: sudo service cron start"
}
