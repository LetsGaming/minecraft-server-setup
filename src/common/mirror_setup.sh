#!/bin/bash
# The optional creative mirror step of setup. Source it.

# shellcheck source=src/scripts/common/out.sh
source "$(dirname "${BASH_SOURCE[0]}")/../scripts/common/out.sh"
# shellcheck source=src/common/config.sh
source "$(dirname "${BASH_SOURCE[0]}")/config.sh"

# The optional creative mirror (docs/mirror.md): set up from the MIRROR block of
# variables.json, or from --mirror-source / --mirror-target. It runs after the
# install already counts as a success, so it can never roll the install back. On a
# target a failure also blocks the automatic start: the first start would create a
# world with the wrong seed and no plot dimension.
run_mirror_setup() {
  local role="" remote host seed scripts_dir cmd
  local -a args CONFIG
  if [[ "${MIRROR_SOURCE:-false}" == true && "${MIRROR_TARGET:-false}" == true ]]; then
    warn "--mirror-source and --mirror-target cannot be used together; the mirror was not set up."
    return 0
  fi
  [[ "${MIRROR_SOURCE:-false}" == true ]] && role=source
  [[ "${MIRROR_TARGET:-false}" == true ]] && role=target
  # Unreadable values stay empty.
  read_config MIRROR.ENABLED MIRROR.ROLE MIRROR.REMOTE MIRROR.SYNC_MODS MIRROR.EXTRAS MIRROR.PERMISSIONS JAVA.SERVER.SEED || CONFIG=()
  if [[ -z "$role" && "${CONFIG[0]:-}" == true ]]; then
    role="${CONFIG[1]:-}"
  fi
  [[ "$role" == source || "$role" == target ]] || return 0

  scripts_dir="$MAIN_DIR/$TARGET_DIR_NAME/scripts/$INSTANCE_NAME"
  log "Setting up the creative mirror ($role)..."
  args=(setup "$role" --scripts-dir "$scripts_dir")
  if [[ "$role" == target ]]; then
    remote="${CONFIG[2]:-}"
    host="${remote#mcsync@}"
    if [[ -z "$host" ]]; then
      warn "A mirror target needs MIRROR.REMOTE (mcsync@address of the survival server) in variables.json; the mirror was not set up."
      warn "The server is not started, so it does not create the wrong world. Run mirror.sh setup target and mirror.sh prepare, then start it."
      NO_START=true
      return 0
    fi
    # A server created as a target runs the source's mods, unless variables.json
    # says "SYNC_MODS": false, and takes over its EssentialCommands homes, unless
    # variables.json lists its own MIRROR.EXTRAS.
    args+=(--source "$host")
    [[ "${CONFIG[3]:-}" == false ]] || args+=(--sync-mods)
    [[ -n "${CONFIG[4]:-}" ]] || args+=(--homes)
  fi
  printf -v cmd '%q ' bash "$SCRIPT_DIR/mirror.sh" "${args[@]}"
  if ! run_or_echo "$cmd"; then
    warn "Setting up the creative mirror failed (see above); the server itself is installed."
    [[ "$role" == target ]] && NO_START=true
    return 0
  fi
  if [[ "$role" == target ]]; then
    seed="${CONFIG[6]:-}"
    args=(prepare --scripts-dir "$scripts_dir")
    [[ -z "$seed" ]] || args+=(--seed "$seed")
    if [[ "${MIRROR_NO_PERMISSIONS:-false}" == true || "${CONFIG[5]:-}" == false ]]; then
      args+=(--no-permissions)
    fi
    printf -v cmd '%q ' bash "$SCRIPT_DIR/mirror.sh" "${args[@]}"
    if ! run_or_echo "$cmd"; then
      warn "Preparing the creative server failed (see above). It was NOT started, so no world exists yet."
      warn "Fix the problem, run 'mirror.sh prepare --instance $INSTANCE_NAME', then start the server."
      NO_START=true
      return 0
    fi
    # prepare enabled RCON; a wrapper deployed earlier in this run still has it off.
    if [[ -f "$MAIN_DIR/$TARGET_DIR_NAME/services/api-server/api-server-config.json" ]]; then
      log "Updating the API wrapper with the server's RCON settings..."
      run_or_echo "node \"$SCRIPT_DIR/src/setup/management/create_api_server_service.js\"" || warn "Could not update the API wrapper; run main.sh --api-server again to refresh it."
    fi
  fi
  log "The mirror still has to be paired with the other server: see docs/mirror.md."
}
