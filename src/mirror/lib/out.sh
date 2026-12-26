#!/bin/bash
# The suite's output helper, seen from a checkout. mirror.sh setup copies the
# real file over this one in the installed mirror, which has no src/scripts.
# shellcheck source=src/scripts/common/out.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/common/out.sh"
