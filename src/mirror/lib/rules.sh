#!/bin/bash
# Rules that mirror.sh, prepare.sh and the jobs (through common.sh) must agree
# on. Sourced: constants and functions only, so loading it has no effect and
# needs no instance.

MIRROR_DEFAULT_MAX_SNAPSHOT_AGE_H=30

# Case-insensitive alternation of jar names of mods that change world generation.
MIRROR_DEFAULT_WORLDGEN_MODS='c2me|terralith|tectonic|lithostitched|nullscape|incendium|biomesoplenty|buildlimit|worldgen'

# Names under the world folder that are never mirrored: they hold this server's
# own state (inventories, advancements, level data, the dimensions themselves).
MIRROR_EXTRAS_DENY='^(dimensions|players|playerdata|advancements|stats|data|datapacks|region|entities|poi|dimensional-inventories|level\.dat.*|session\.lock|\.|\.\.)$'

# src/common/mirror_flags.sh and src/setup/management/apply_mirror_flags.js repeat this pattern for use before the mirror is installed.
MIRROR_HOST_RE='^[A-Za-z0-9._:-]+$'

mirror_manifest_get() { awk -F= -v k="$1" '$1 == k { sub(/^[^=]*=/, ""); print; exit }' "$2" 2> /dev/null; }

# mirror_read_level_name <server-dir>: level-name from server.properties ("world"
# when unset). Prints the name and returns 1 when it is not a plain folder name.
mirror_read_level_name() {
  local name
  name="$(sed -n 's/^level-name=//p' "$1/server.properties" 2> /dev/null | tail -n 1 | tr -d '\r')"
  name="${name:-world}"
  printf '%s\n' "$name"
  [[ "$name" =~ ^[A-Za-z0-9._-]+$ && "$name" != ".." ]]
}
