#!/bin/bash
# validate.sh — prerequisite check for management scripts
# Source this file and call run_validate to verify the environment
# without performing any action.
#
# Usage in a management script:
#   source "$SCRIPT_DIR/common/validate.sh"
#   [[ "$1" == "--validate" ]] && run_validate && exit 0

# shellcheck source=src/scripts/common/out.sh
source "$(dirname "${BASH_SOURCE[0]}")/out.sh"
# Avoid double-sourcing
if [[ -n "$_VALIDATE_LOADED" ]]; then return 0 2>/dev/null || true; fi
_VALIDATE_LOADED=1

run_validate() {
  local errors=0
  local warnings=0

  echo "[validate] Checking management prerequisites..."
  echo

  # 1. variables.txt
  local vars_file="$SCRIPT_DIR/common/variables.txt"
  if [[ -f "$vars_file" ]]; then
    ok "variables.txt found"
  else
    error "variables.txt not found at $vars_file"
    echo "    Run setup first, or check that SCRIPT_DIR is correct."
    errors=$((errors + 1))
  fi

  # 2. SERVER_PATH directory
  if [[ -n "$SERVER_PATH" && -d "$SERVER_PATH" ]]; then
    ok "SERVER_PATH exists: $SERVER_PATH"
  elif [[ -z "$SERVER_PATH" ]]; then
    error "SERVER_PATH is not set (variables.txt not loaded?)"
    errors=$((errors + 1))
  else
    error "SERVER_PATH does not exist: $SERVER_PATH"
    errors=$((errors + 1))
  fi

  # 3. systemd service
  local service="${INSTANCE_NAME}.service"
  if systemctl list-unit-files "$service" &>/dev/null && \
     systemctl list-unit-files "$service" | grep -q "$service"; then
    local status
    status=$(systemctl is-active "$service" 2>/dev/null || echo "unknown")
    ok "Service $service found (status: $status)"
  else
    warn "Service $service not installed (--no-service setup?)"
    warnings=$((warnings + 1))
  fi

  # 4. screen availability
  if command -v screen &>/dev/null; then
    ok "screen is available"
  else
    error "screen not found; server control will fail"
    errors=$((errors + 1))
  fi

  # 5. RCON (if enabled)
  if [[ "$USE_RCON" == "true" ]]; then
    if command -v node &>/dev/null; then
      ok "RCON enabled, node available"
    else
      error "RCON enabled but node not found"
      errors=$((errors + 1))
    fi
    if [[ -n "$RCON_PASSWORD" ]]; then
      ok "RCON_PASSWORD is set"
    else
      warn "RCON_PASSWORD is empty"
      warnings=$((warnings + 1))
    fi
  else
    ok "RCON disabled; using screen"
  fi

  # 6. jq (for webhook)
  if [[ -n "$WEBHOOK_URL" && "$WEBHOOK_URL" != "none" ]]; then
    if command -v jq &>/dev/null; then
      ok "jq available (required for webhooks)"
    else
      warn "jq not found; webhook notifications will be skipped"
      warnings=$((warnings + 1))
    fi
  fi

  echo
  echo "=== Validation result ==="
  if [[ $errors -gt 0 ]]; then
    error "$errors error(s); management scripts will likely fail"
    return 1
  elif [[ $warnings -gt 0 ]]; then
    warn "$warnings warning(s); management scripts should work but check above"
    return 0
  else
    ok "All checks passed"
    return 0
  fi
}
