#!/usr/bin/env bash
# verify.sh [--from STAGE] [--to STAGE]: records the stages it would run.
set -euo pipefail
# shellcheck source=tests/fixtures/workflows/sim/stubs/lib.bash
. "$(dirname "${BASH_SOURCE[0]}")/sim-stub-lib.bash"
record verify "$@"
stages=(unit integration slow build post-build system-build vm-a vm-b)
from=0 to=7
while (($# > 0)); do
  for i in "${!stages[@]}"; do
    [[ "${stages[i]}" != "${2-}" ]] || { [[ "$1" == --from ]] && from=$i || to=$i; }
  done
  shift 2 || refuse "usage"
done
need_guix
for ((i = from; i <= to; i++)); do
  [[ "${stages[i]}" != integration ]] || need_history
  record stage "${stages[i]}"
  if [[ "${stages[i]}" == build ]]; then
    touch "$SIM_JOBDIR/built"
    store_path
  fi
  echo "${stages[i]}: pass (0s)"
done
fail_if_asked
