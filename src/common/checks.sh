#!/bin/bash
set -e

# shellcheck source=src/scripts/common/out.sh
source "$(dirname "${BASH_SOURCE[0]}")/../scripts/common/out.sh"
check_root() {
  if [ "$(id -u)" -eq 0 ]; then
    error "Do not run this script as root."
    echo "Try: sudo -u <username> bash main.sh"
    exit 1
  fi
}

require_sudo() {
  if ! sudo -v; then
    error "This script requires sudo privileges."
    exit 1
  fi
}

HOST_HAS_SYSTEMD=true

check_platform() {
  local missing="" id id_like
  command -v apt-get > /dev/null 2>&1 || missing="${missing:+$missing, }the apt package manager (apt-get)"
  id="$(detect_os_id)"
  id_like="$(detect_os_id_like)"
  case " ${id,,} ${id_like,,} " in
    *debian* | *ubuntu*) ;;
    *) missing="${missing:+$missing, }a Debian-family operating system (found: ${id:-unknown})" ;;
  esac
  if [ -n "$missing" ]; then
    error "This computer is missing: $missing."
    echo "This tool supports Debian and Ubuntu. Nothing was changed."
    exit 1
  fi
  if [ ! -d "${MC_SETUP_SYSTEMD_DIR:-/run/systemd/system}" ]; then
    HOST_HAS_SYSTEMD=false
    # The job scripts run as their own processes and read this to pick cron.
    export SYSTEMD_USABLE=false
    echo "NOTICE: systemd is not running on this computer (a container, or WSL without systemd)."
    echo "NOTICE: Setup goes on without a service, and scheduled jobs use cron."
  fi
}
