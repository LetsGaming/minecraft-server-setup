#!/bin/bash
# Rollback of a failed setup: what existed before, and how to undo only the rest.
# Source it. The state it records is declared in setup.sh.
#
# Re-running setup to add an instance is a supported flow, so a failed run must
# undo only what that run created, never the whole base directory: that would
# take every other instance, world and backup with it.

# shellcheck source=src/scripts/common/out.sh
source "$(dirname "${BASH_SOURCE[0]}")/../scripts/common/out.sh"
# shellcheck source=src/common/config.sh
source "$(dirname "${BASH_SOURCE[0]}")/config.sh"

# Paths a setup run for this instance creates, in the order they are removed.
_rollback_paths() {
  local base="$MAIN_DIR/$TARGET_DIR_NAME"
  printf '%s\n' \
    "$base/instances/$INSTANCE_NAME" \
    "$base/scripts/$INSTANCE_NAME" \
    "$base/backups/$INSTANCE_NAME" \
    "$base/services/api-server" \
    "$base/services"
  local custom
  local -a CONFIG
  read_config BACKUPS.BACKUPS_PATH || true
  custom="${CONFIG[0]:-}"
  [[ -n "$custom" && "$custom" != none ]] && printf '%s\n' "$custom"
  return 0
}

# Units this run may create. The backup and restart jobs are a service plus a
# timer each; the removal below handles both files of a name.
_rollback_units() {
  printf '%s\n' "$INSTANCE_NAME" "${TARGET_DIR_NAME}-api-server" "${TARGET_DIR_NAME}-manager" \
    "${INSTANCE_NAME}-backup" "${INSTANCE_NAME}-restart"
}

# Call once, after the config is validated and before the first change.
snapshot_setup_state() {
  resolve_instance_vars
  local base="$MAIN_DIR/$TARGET_DIR_NAME"
  [[ -e "$base" ]] && _PRE_BASE_EXISTED=true
  local p u
  while IFS= read -r p; do
    [[ -z "$p" ]] && continue
    if [[ -e "$p" ]]; then _PRE_PATH_EXISTED["$p"]=true; else _PRE_PATH_EXISTED["$p"]=false; fi
  done < <(_rollback_paths)
  while IFS= read -r u; do
    if [[ -e "${SYSTEMD_UNIT_DIR:-/etc/systemd/system}/${u}.service" || -e "${SYSTEMD_UNIT_DIR:-/etc/systemd/system}/${u}.timer" ]]; then _PRE_UNIT_EXISTED["$u"]=true; else _PRE_UNIT_EXISTED["$u"]=false; fi
  done < <(_rollback_units)
  local api_config="$base/services/api-server/api-server-config.json"
  if [[ -f "$api_config" ]]; then
    _PRE_API_CONFIG_COPY=$(mktemp)
    # shellcheck disable=SC2024  # sudo reads the file; the copy is ours on purpose
    sudo cat "$api_config" > "$_PRE_API_CONFIG_COPY" 2>/dev/null || _PRE_API_CONFIG_COPY=""
  fi
  _PRE_CRONTAB_FILE=$(mktemp)
  if crontab -l > "$_PRE_CRONTAB_FILE" 2>/dev/null; then _PRE_CRONTAB_EXISTED=true; fi
  _ROLLBACK_ARMED=true
  if [[ "$_PRE_BASE_EXISTED" == true ]]; then
    warn "$base already exists. If this run fails, only what it created is rolled back;"
    warn "existing instances, worlds and backups are left as they are."
  fi
}

# True when a path is safe to hand to rm -rf: absolute, under MAIN_DIR, and
# not MAIN_DIR, the base dir or / itself.
_rollback_path_ok() {
  local p="$1" base="$MAIN_DIR/$TARGET_DIR_NAME"
  [[ "$p" == /* && "$p" != "/" && "$p" != "$MAIN_DIR" && "$p" != "$MAIN_DIR/" && "$p" != "$base" && "$p" != "$base/" ]] || return 1
  [[ "$p" != *"/../"* && "$p" != *"/.." && "$p" != *"/./"* && "$p" != *"/." ]]
}

run_rollback() {
  warn "Setup failed, rolling back what this run changed..."

  if [[ "$_ROLLBACK_ARMED" != true ]]; then
    warn "Nothing was recorded before the failure, leaving everything in place."
    warn "You may need to clean up manually."
    return 0
  fi

  local base="$MAIN_DIR/$TARGET_DIR_NAME"

  # Units this run installed. A unit that existed before (the shared
  # api-server unit of an earlier instance) is left running and in place.
  local u ext removed_unit=false
  while IFS= read -r u; do
    [[ "${_PRE_UNIT_EXISTED[$u]:-true}" == false ]] || continue
    # The timer goes first so it cannot start its service again.
    for ext in timer service; do
      if [[ -e "${SYSTEMD_UNIT_DIR:-/etc/systemd/system}/${u}.${ext}" ]]; then
        log "Removing ${ext}: ${u}.${ext}"
        sudo systemctl stop    "${u}.${ext}" 2>/dev/null || true
        sudo systemctl disable "${u}.${ext}" 2>/dev/null || true
        sudo rm -f "${SYSTEMD_UNIT_DIR:-/etc/systemd/system}/${u}.${ext}"
        removed_unit=true
      fi
    done
  done < <(_rollback_units)
  [[ "$removed_unit" == true ]] && { sudo systemctl daemon-reload 2>/dev/null || true; }

  # The crontab goes back to exactly what it was, rather than losing every
  # line that mentions the base dir (other instances' backups included).
  if [[ -n "$_PRE_CRONTAB_FILE" ]]; then
    if [[ "$_PRE_CRONTAB_EXISTED" == true ]]; then
      crontab "$_PRE_CRONTAB_FILE" 2>/dev/null || warn "Could not restore the previous crontab."
    else
      crontab -r 2>/dev/null || true
    fi
    rm -f "$_PRE_CRONTAB_FILE"
  fi

  # The shared wrapper's config goes back to what it was, without this
  # run's instance in it; contents only, so its owner, mode and ACL stay.
  local api_config="$base/services/api-server/api-server-config.json"
  if [[ -n "$_PRE_API_CONFIG_COPY" ]]; then
    if [[ -f "$api_config" ]] && ! cmp -s "$_PRE_API_CONFIG_COPY" "$api_config"; then
      log "Restoring $api_config"
      sudo tee "$api_config" < "$_PRE_API_CONFIG_COPY" > /dev/null || warn "Could not restore $api_config."
    fi
    rm -f "$_PRE_API_CONFIG_COPY"
  fi

  if [[ "$_PRE_BASE_EXISTED" == false ]]; then
    # Everything under the base dir is this run's.
    if [[ -d "$base" ]] && _rollback_path_ok "$base/x"; then
      log "Removing $base (created by this run)"
      sudo rm -rf -- "$base"
    fi
  fi
  # Paths outside the base dir (a custom BACKUPS_PATH), and the per-instance
  # paths of a run into an existing base dir: only those this run created.
  local p
  for p in "${!_PRE_PATH_EXISTED[@]}"; do
    [[ "${_PRE_PATH_EXISTED[$p]}" == false && -e "$p" ]] || continue
    if _rollback_path_ok "$p"; then
      log "Removing $p (created by this run)"
      sudo rm -rf -- "$p"
    else
      warn "Not removing '$p': not a path this rollback may delete."
    fi
  done

  # Remove source-tree artifacts written during setup
  local src_common="$SCRIPT_DIR/src/scripts/common"
  sudo rm -f "$src_common/variables.txt"
  sudo rm -f "$src_common/curseforge.txt"
  sudo rm -f "$src_common/downloaded_versions.json"
  sudo rm -rf "$SCRIPT_DIR/src/vanilla/temp"
  sudo rm -rf "$SCRIPT_DIR/src/setup/download/temp"

  warn "Rollback complete. Re-run the setup script when you are ready."
}
