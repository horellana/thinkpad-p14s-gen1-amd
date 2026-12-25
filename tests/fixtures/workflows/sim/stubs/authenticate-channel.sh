#!/usr/bin/env bash
# authenticate-channel.sh: records the commit it would authenticate.
set -euo pipefail
# shellcheck source=tests/fixtures/workflows/sim/stubs/lib.bash
. "$(dirname "${BASH_SOURCE[0]}")/sim-stub-lib.bash"
record authenticate "$@"
need_guix
need_history
