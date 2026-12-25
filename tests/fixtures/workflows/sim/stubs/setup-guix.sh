#!/usr/bin/env bash
# ci/setup-guix.sh: marks that this job has Guix.
set -euo pipefail
# shellcheck source=tests/fixtures/workflows/sim/stubs/lib.bash
. "$(dirname "${BASH_SOURCE[0]}")/../scripts/sim-stub-lib.bash"
# copied to ci/, so the library is in ../scripts
touch "$SIM_JOBDIR/guix"
