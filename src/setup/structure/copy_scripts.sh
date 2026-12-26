#!/bin/bash
set -e

# Replaces copy_scripts.js — copies the runtime management scripts into this
# instance's scripts dir, then installs the update tooling's npm deps.
#
# The API wrapper is not part of these scripts: it is a shared, single-process
# deployment that create_api_server_service.js installs from its release at
# <target>/services/api-server/. A checkout from the submodule days can still
# hold an untracked src/scripts/api-server/; it is skipped.

# shellcheck source=src/scripts/common/out.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/common/out.sh"
: "${SCRIPT_DIR:?SCRIPT_DIR not set}"
: "${MAIN_DIR:?MAIN_DIR not set}"
: "${TARGET_DIR_NAME:?TARGET_DIR_NAME not set}"
: "${INSTANCE_NAME:?INSTANCE_NAME not set}"

SOURCE_DIR="$SCRIPT_DIR/src/scripts"
SCRIPTS_DIR="$MAIN_DIR/$TARGET_DIR_NAME/scripts/$INSTANCE_NAME"

mkdir -p "$SCRIPTS_DIR"

shopt -s dotglob nullglob
for entry in "$SOURCE_DIR"/*; do
  name="$(basename "$entry")"
  [ "$name" = "api-server" ] && continue  # leftover submodule checkout
  cp -r "$entry" "$SCRIPTS_DIR/"
done
shopt -u dotglob nullglob

echo "Scripts copied successfully."

# Install npm dependencies for the update tooling.
UPDATE_DIR="$SCRIPTS_DIR/update"
if [ -f "$UPDATE_DIR/package.json" ]; then
  echo "Installing npm dependencies in scripts/$INSTANCE_NAME/update..."
  # npm ci from the shipped lockfile when there is one (S-027).
  if ( cd "$UPDATE_DIR" && if [ -f package-lock.json ]; then npm ci --omit=dev; else npm install --omit=dev; fi ); then
    echo "  done"
  else
    error "Failed to install in $UPDATE_DIR"
    exit 1
  fi
fi

echo "All script dependencies installed."
