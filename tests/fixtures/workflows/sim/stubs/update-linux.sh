#!/usr/bin/env bash
# update-linux.sh: the kernel update workflow has no business running it.
set -euo pipefail
# shellcheck source=tests/fixtures/workflows/sim/stubs/lib.bash
. "$(dirname "${BASH_SOURCE[0]}")/sim-stub-lib.bash"
record update-linux "$@"
refuse "update-linux.sh was run"
