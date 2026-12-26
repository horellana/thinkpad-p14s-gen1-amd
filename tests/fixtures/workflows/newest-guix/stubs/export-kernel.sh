#!/usr/bin/env bash
# export-kernel.sh OUTDIR, asking the guix on PATH what the real one asks: the
# commit ("describe"), the built kernel ("build --dry-run") and its nar hash.
set -euo pipefail
# shellcheck source=tests/fixtures/workflows/sim/stubs/lib.bash
. "$(dirname "${BASH_SOURCE[0]}")/sim-stub-lib.bash"
record export "$@"
(($# == 1)) || refuse "usage"
[[ ! -e "$1" || -z "$(ls -A -- "$1")" ]] || refuse "not empty: $1"
commit=$(git -C "$repo" rev-parse HEAD)
guix_commit=$(guix describe -f json | jq -er '.[] | select(.name == "guix") | .commit')
item=$(guix build --dry-run -L "$repo/channel" linux-thinkpad-p14s-gen1-amd)
hash=$(guix hash -S nar "$item") || refuse "the kernel is not built by this Guix"
mkdir -p "$1"
printf 'archive of %s\n' "$item" >"$1/kernel.nar.zst"
sum=$(sha256sum "$1/kernel.nar.zst")
jq -n --arg commit "$commit" --arg guix_commit "$guix_commit" --arg path "$item" \
  --arg hash "sha256:$hash" --arg sum "${sum%% *}" \
  --argjson size "$(stat -c %s "$1/kernel.nar.zst")" \
  '{commit: $commit, guix_commit: $guix_commit, store_path: $path,
    nar_hash: $hash, nar_size: 4096, archive_sha256: $sum, archive_size: $size,
    references: []}' >"$1/kernel.json"
