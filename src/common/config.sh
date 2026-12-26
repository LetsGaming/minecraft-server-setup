#!/bin/bash
# Reading variables.json from the setup scripts with one node process.

_CONFIG_PRINTER="$(cd "$(dirname "${BASH_SOURCE[0]}")/../setup/common" && pwd)/printVariables.js"

# read_config KEY...: fills CONFIG with the values, in the order asked. Returns 1
# and leaves CONFIG incomplete when the file cannot be read. Declare CONFIG
# local in the calling function.
read_config() {
  CONFIG=()
  local value
  while IFS= read -r -d '' value; do
    CONFIG+=("$value")
  done < <(node "$_CONFIG_PRINTER" "$SCRIPT_DIR/variables.json" "$@" 2> /dev/null)
  [[ ${#CONFIG[@]} -eq $# ]]
}
