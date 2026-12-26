#!/bin/bash
# New variables that get appended to variables.txt (plan and step 6).
# Sourced by migrate.sh: functions and constants only, nothing runs when it is loaded.
# shellcheck disable=SC2154  # reads globals that migrate.sh and the other modules set

NEW_VARS=()

# The lines and their values come from the key schema of this checkout.
plan_new_variables() {
  local defaults entry varname
  local -a new_var_defaults
  if ! defaults=$(node "$MIGRATE_SCRIPT_DIR/src/setup/common/schema.js"); then
    err "Could not read the new variables from $MIGRATE_SCRIPT_DIR/src/setup/common/schema.js (is node installed?)"
    exit 1
  fi
  mapfile -t new_var_defaults <<< "$defaults"
  for entry in "${new_var_defaults[@]}"; do
    varname="${entry%%=*}"
    if ! grep -q "^${varname}=" "$VARS_FILE" 2>/dev/null; then
      NEW_VARS+=("$entry"); info "ADD VAR $varname"
    fi
  done
  return 0
}

# Step 6.
add_new_variables() {
  echo; echo -e "${BOLD}Step 6: Update variables.txt${NC}"

  if [[ ${#NEW_VARS[@]} -gt 0 ]]; then
    if ! $DRY_RUN; then
      { echo ""; echo "# ── Added by migration $(date +%Y-%m-%d) ──"
        for entry in "${NEW_VARS[@]}"; do echo "$entry"; done
      } >> "$VARS_FILE"
    fi
    log "Added ${#NEW_VARS[@]} new variable(s)"
    for entry in "${NEW_VARS[@]}"; do info "  ${entry%%=*} = ${entry#*=}"; done
  else
    log "variables.txt already has all required variables"
  fi
  return 0
}
