#!/bin/bash
# Checks before setup: variables.json exists, and --check. Source it.

# shellcheck source=src/scripts/common/out.sh
source "$(dirname "${BASH_SOURCE[0]}")/../scripts/common/out.sh"
# shellcheck source=src/common/config.sh
source "$(dirname "${BASH_SOURCE[0]}")/config.sh"

# variables.json holds this install's secrets, so it is not tracked by git
# (S-028); a fresh clone has only variables.example.json. Create the live file
# from it on the first run and stop, so it is edited before anything happens.
ensure_variables_json() {
  local live="$SCRIPT_DIR/variables.json" example="$SCRIPT_DIR/variables.example.json"
  [[ -f "$live" ]] && return 0
  if [[ ! -f "$example" ]]; then
    error "variables.json is missing and there is no variables.example.json to start from."
    exit 1
  fi
  ( umask 077; cp "$example" "$live" )
  warn "Created variables.json from variables.example.json."
  warn "Edit it (instance name, RCON, API key, ...), then run this again."
  exit 1
}

# ── Preflight validation (--check mode) ──

run_preflight_check() {
  local errors=0
  local warnings=0

  echo "=== Preflight Check ==="
  echo

  # 1. Check variables.json
  echo "[CHECK] Validating variables.json..."
  if node -e "require('$SCRIPT_DIR/src/setup/common/loadVariables')()" 2>/dev/null; then
    ok "variables.json is valid"
    resolve_instance_vars
  else
    error "variables.json validation failed"
    node -e "require('$SCRIPT_DIR/src/setup/common/loadVariables')()" 2>&1 | sed 's/^/    /'
    errors=$((errors + 1))
  fi

  # 2. Check Node.js
  echo "[CHECK] Node.js..."
  if command -v node &>/dev/null; then
    local node_version
    node_version=$(node -v)
    ok "Node.js $node_version found"
  else
    error "Node.js not found"
    errors=$((errors + 1))
  fi

  # 3. Check npm dependencies
  echo "[CHECK] npm dependencies..."
  if [ -d "$SCRIPT_DIR/node_modules" ]; then
    ok "node_modules present"
  else
    error "node_modules not found: run 'npm install'"
    errors=$((errors + 1))
  fi

  # 4. Check required tools
  echo "[CHECK] Required tools..."
  # cron and setfacl live in /usr/sbin, which a normal user's PATH can lack.
  local tool_path="$PATH:${PREFLIGHT_EXTRA_PATH:-/usr/sbin:/sbin}"
  for tool in screen rsync zstd tar curl jq unzip cron setfacl; do
    if PATH="$tool_path" command -v "$tool" &>/dev/null; then
      ok "$tool"
    else
      error "$tool not found"
      errors=$((errors + 1))
    fi
  done

  # 5. Check CurseForge API config (only needed with --modpack)
  echo "[CHECK] CurseForge config..."
  local cf_config="$SCRIPT_DIR/src/setup/download/json/curseforge_variables.json"
  if [ "${MODPACK:-false}" != true ]; then
    echo "  - skipped (vanilla/Fabric setup; use --modpack for a CurseForge pack)"
  elif [ -f "$cf_config" ]; then
    local api_key pack_id
    api_key=$(node -e "console.log(require('$cf_config').api_key)" 2>/dev/null)
    pack_id=$(node -e "console.log(require('$cf_config').pack_id)" 2>/dev/null)
    if [[ "$api_key" == "none" || -z "$api_key" ]]; then
      warn "API key not set (required for modpack setup)"
      warnings=$((warnings + 1))
    else
      ok "API key configured"
    fi
    if [[ "$pack_id" == "none" || -z "$pack_id" ]]; then
      warn "Pack ID not set (required for modpack setup)"
      warnings=$((warnings + 1))
    else
      ok "Pack ID configured ($pack_id)"
    fi
  else
    warn "curseforge_variables.json not found"
    warnings=$((warnings + 1))
  fi

  # 6. Check disk space
  echo "[CHECK] Disk space..."
  local avail_gb
  avail_gb=$(df -BG "$HOME" | tail -1 | awk '{print $4}' | tr -d 'G')
  if (( avail_gb < 5 )); then
    error "Only ${avail_gb}GB available, need at least 5GB"
    errors=$((errors + 1))
  else
    ok "${avail_gb}GB available"
  fi

  # Read once for the checks below; with an unreadable file every value is empty.
  local -a CONFIG
  read_config SERVER_CONTROL.USE_RCON SERVER_CONTROL.RCON_PASSWORD SERVER_CONTROL.RCON_PORT \
    NOTIFICATIONS.WEBHOOK_URL API_SERVER.ENABLED API_SERVER.PORT API_SERVER.API_KEY || CONFIG=()

  # 7. Check RCON config
  echo "[CHECK] RCON config..."
  local use_rcon="${CONFIG[0]:-}"
  if [ "$use_rcon" = "true" ]; then
    local rcon_pw="${CONFIG[1]:-}"
    if [[ -z "$rcon_pw" ]]; then
      error "RCON enabled but no password set"
      errors=$((errors + 1))
    else
      ok "RCON enabled (port ${CONFIG[2]:-})"
    fi
  else
    ok "Using screen mode (RCON disabled)"
  fi

  # 8. Check webhook config
  echo "[CHECK] Webhook config..."
  local webhook_url="${CONFIG[3]:-}"
  if [[ -n "$webhook_url" && "$webhook_url" != "none" ]]; then
    ok "Webhook configured"
  else
    warn "No webhook URL configured (notifications disabled)"
    warnings=$((warnings + 1))
  fi

  # 9. Check API server config
  echo "[CHECK] API server config..."
  local api_enabled="${CONFIG[4]:-}" api_port="${CONFIG[5]:-}" api_key="${CONFIG[6]:-}"
  if [ "$api_enabled" = "true" ]; then
    if [[ -z "$api_key" ]]; then
      warn "API_SERVER enabled but no API_KEY set (the wrapper will refuse to start)"
      warnings=$((warnings + 1))
    elif [[ "$api_key" == "replace-with-a-long-random-secret" ]]; then
      error "API_KEY is still the example's placeholder: generate one: openssl rand -hex 32"
      warnings=$((warnings + 1))
    elif [[ ${#api_key} -lt 32 ]]; then
      warn "API_KEY is shorter than 32 characters: the wrapper will refuse to start (openssl rand -hex 32)"
      warnings=$((warnings + 1))
    else
      ok "API server enabled (port $api_port, key configured)"
    fi
    # Check that node is available (required to run the wrapper)
    if ! command -v node &>/dev/null; then
      error "node not found, required to run the API wrapper"
      errors=$((errors + 1))
    fi
  else
    ok "API server disabled (set API_SERVER.ENABLED=true to enable)"
  fi

  # 10. Retired web interface: warn if its service is left over
  echo "[CHECK] Retired web interface..."
  if [[ -z "${TARGET_DIR_NAME:-}" ]]; then
    echo "  - skipped (needs a valid variables.json)"
  elif systemctl list-unit-files "${TARGET_DIR_NAME}-manager.service" &>/dev/null; then
    echo "  ! ${TARGET_DIR_NAME}-manager.service still exists"
    echo "    Run migrate.sh, or remove it by hand: see docs/retiring-web-interface.md"
  fi

  # Summary
  echo
  echo "=== Result ==="
  if [ $errors -eq 0 ]; then
    ok "All checks passed ($warnings warning(s)). Ready to run setup."
    return 0
  else
    error "$errors error(s), $warnings warning(s). Fix errors before running setup."
    return 1
  fi
}
