#!/bin/bash
set -e

# shellcheck source=src/common/config.sh
source "$(dirname "${BASH_SOURCE[0]}")/config.sh"

set_flags_from_defaults() {
  if [ "$ACCEPT_ALL" = true ]; then
    if [[ ! "$*" =~ "--no-start" ]]; then NO_START=false; fi
    if [[ ! "$*" =~ "--agree-eula" ]]; then EULA=true; fi
    if [[ ! "$*" =~ "--no-service" ]]; then NO_SERVICE=false; fi
    if [[ ! "$*" =~ "--no-backup" ]]; then NO_BACKUP=false; fi
    if [[ ! "$*" =~ "--api-server" ]]; then SETUP_API_SERVER=false; fi
  fi
}

api_server_enabled_in_config() {
  local -a CONFIG
  read_config API_SERVER.ENABLED || return 1
  [ "${CONFIG[0]}" = "true" ]
}

prompt_for_flags() {
  if [ "$ACCEPT_ALL" = false ]; then
    if [ "$NO_START" = false ]; then
      ask_yes_no "Do you wish to start the server?" && NO_START=false || NO_START=true
    fi
    if [ "$EULA" = false ]; then
      ask_yes_no "Do you agree to the EULA?" && EULA=true || EULA=false
    fi
    if [ "$NO_SERVICE" = false ]; then
      ask_yes_no "Do you want a systemd service?" && NO_SERVICE=false || NO_SERVICE=true
    fi
    if [ "$NO_BACKUP" = false ]; then
      ask_yes_no "Do you want a backup job?" && NO_BACKUP=false || NO_BACKUP=true
    fi
    if [ "$SETUP_API_SERVER" = false ]; then
      if api_server_enabled_in_config; then
        SETUP_API_SERVER=true
      else
        ask_yes_no "Do you want to set up the minecraft-bot API wrapper?" && SETUP_API_SERVER=true || SETUP_API_SERVER=false
      fi
    fi
  fi
}
