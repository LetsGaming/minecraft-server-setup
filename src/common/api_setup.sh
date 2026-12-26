#!/bin/bash
# Deploys the API wrapper during setup. Source it.

# shellcheck source=src/scripts/common/out.sh
source "$(dirname "${BASH_SOURCE[0]}")/../scripts/common/out.sh"
# shellcheck source=src/common/config.sh
source "$(dirname "${BASH_SOURCE[0]}")/config.sh"

# Deploys the API wrapper. With API_SERVER.SERVICE_USER set the wrapper gets its
# own unprivileged user (docs/service-user.md): the user and its grants are made
# before the wrapper is deployed and again after (the wrapper's own folder only
# exists once it is deployed), and the service starts only when both are done.
setup_api_wrapper() {
  local svc scripts_dir node_path bash_path
  local -a CONFIG
  # The wrapper refuses to start without a key; --api-server on a config that has
  # none (the Default route writes an empty one) would deploy a crash loop.
  run_or_echo "node \"$SCRIPT_DIR/src/setup/management/ensure_api_key.js\" \"$SCRIPT_DIR/variables.json\""
  read_config API_SERVER.SERVICE_USER
  svc="${CONFIG[0]}"
  if [ -z "$svc" ]; then
    run_or_echo "node \"$SCRIPT_DIR/src/setup/management/create_api_server_service.js\""
    return
  fi

  scripts_dir="$MAIN_DIR/$TARGET_DIR_NAME/scripts/$INSTANCE_NAME"
  node_path=$(command -v node)
  bash_path=$(command -v bash)
  local su="sudo bash \"$SCRIPT_DIR/src/setup/management/service_user.sh\" --scripts-dir \"$scripts_dir\" --user \"$svc\" --node-path \"$node_path\" --bash-path \"$bash_path\""
  log "Creating the wrapper's service user '$svc' and its grants..."
  run_or_echo "$su"
  run_or_echo "node \"$SCRIPT_DIR/src/setup/management/create_api_server_service.js\""
  log "Granting '$svc' access to the deployed wrapper..."
  run_or_echo "$su"
  run_or_echo "sudo systemctl restart \"${TARGET_DIR_NAME}-api-server.service\""
}
