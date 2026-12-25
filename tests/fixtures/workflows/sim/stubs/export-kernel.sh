#!/usr/bin/env bash
# export-kernel.sh OUTDIR: the description of the built kernel.
set -euo pipefail
# shellcheck source=tests/fixtures/workflows/sim/stubs/lib.bash
. "$(dirname "${BASH_SOURCE[0]}")/sim-stub-lib.bash"
record export "$@"
(($# == 1)) || refuse "usage"
need_guix
[[ -e "$SIM_JOBDIR/built" ]] || refuse "the kernel is not built"
[[ ! -e "$1" || -z "$(ls -A -- "$1")" ]] || refuse "not empty: $1"
mkdir -p "$1"
echo archive >"$1/kernel.nar.zst"
jq -n --arg commit "$(git -C "$repo" rev-parse HEAD)" --arg path "$(store_path)" \
  --arg hash "sha256:$(repeat a 52)" \
  '{commit: $commit, store_path: $path, nar_hash: $hash}' >"$1/kernel.json"
