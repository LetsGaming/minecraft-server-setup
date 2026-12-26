#!/bin/bash
set -euo pipefail

# Replaces unpack_modpack.js — extracts the downloaded server pack into the
# instance dir and moves any separately-downloaded mods into place. Uses the
# system `unzip` (installed by download_packages.sh), which lets us drop the
# `unzipper` npm dependency entirely.

# shellcheck source=src/scripts/common/out.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/common/out.sh"
: "${SCRIPT_DIR:?SCRIPT_DIR not set}"
: "${MAIN_DIR:?MAIN_DIR not set}"
: "${TARGET_DIR_NAME:?TARGET_DIR_NAME not set}"
: "${INSTANCE_NAME:?INSTANCE_NAME not set}"

TEMP_DIR="$SCRIPT_DIR/src/setup/download/temp"
MODPACK_SOURCE="$TEMP_DIR/server-pack.zip"
MODS_SOURCE="$TEMP_DIR/mods"

INSTANCE_DIR="$MAIN_DIR/$TARGET_DIR_NAME/instances/$INSTANCE_NAME"
MODS_DIR="$INSTANCE_DIR/mods"

if [ ! -f "$MODPACK_SOURCE" ]; then
  error "Modpack archive $MODPACK_SOURCE not found."
  exit 1
fi

# The archive comes from a download. Read its listing before anything is
# written: no entry may point outside the instance folder (an absolute path or a
# ".." segment), and none may be a symbolic link, which a later entry could be
# written through.
while IFS= read -r entry; do
  normalized="${entry//\\//}"
  case "/$normalized/" in
    //* | */../*)
      echo "Refusing the modpack: entry '$entry' leaves the instance folder." >&2
      exit 1
      ;;
  esac
done < <(unzip -Z -1 "$MODPACK_SOURCE")
# Read in full first: with pipefail, grep -q closing the pipe early would hide a link.
listing="$(unzip -Z "$MODPACK_SOURCE" || true)"
if grep -q '^l' <<< "$listing"; then
  echo "Refusing the modpack: it contains a symbolic link." >&2
  exit 1
fi

mkdir -p "$INSTANCE_DIR"
unzip -o -q "$MODPACK_SOURCE" -d "$INSTANCE_DIR"
echo "Modpack unpacked successfully."

if [ -d "$MODS_SOURCE" ]; then
  mkdir -p "$MODS_DIR"
  shopt -s dotglob nullglob
  for f in "$MODS_SOURCE"/*; do
    mv "$f" "$MODS_DIR/"
    echo "Moved $(basename "$f") to $MODS_DIR"
  done
  shopt -u dotglob nullglob
else
  error "Mods directory $MODS_SOURCE not found."
fi
