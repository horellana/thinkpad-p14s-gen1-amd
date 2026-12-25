#!/usr/bin/env bash
# Exports the built kernel into OUTDIR (absent or empty):
#   kernel.nar.zst  the store item's nar, compressed with zstd;
#   kernel.json     commit, guix_commit, store_path, nar_hash, nar_size,
#                   archive_sha256, archive_size and references.
# It never builds: without STORE-ITEM it takes this checkout's kernel from the
# store and fails if it is not built. On failure it leaves neither file.
#
# Needs guix and its daemon, git and jq on PATH.
set -euo pipefail

die() {
  echo "export-kernel: $*" >&2
  exit 1
}

usage="usage: scripts/export-kernel.sh OUTDIR [STORE-ITEM]"
store_item_re='^/gnu/store/[0-9a-df-np-sv-z]{32}-[^/]+$'

[[ $# -eq 1 || $# -eq 2 ]] || die "$usage"
[[ -n "$1" ]] || die "$usage"
item=${2-}
if [[ $# -eq 2 ]]; then
  [[ "$item" =~ $store_item_re && -e "$item" ]] ||
    die "not a store item: '$item'; $usage"
fi

out=$(readlink -m -- "$1")
if [[ -e "$out" ]]; then
  [[ -d "$out" && -z "$(ls -A "$out")" ]] || die "$out exists and is not an empty directory"
  out_existed=1
else
  out_existed=0
fi

for tool in guix git jq sha256sum; do
  command -v "$tool" >/dev/null || die "missing tool: $tool"
done

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

commit=$(git -C "$repo" rev-parse HEAD) || die "cannot read the commit of $repo"
described=$(guix describe -f json) || die "guix describe failed"
guix_commit=$(jq -er '.[] | select(.name == "guix") | .commit' <<<"$described") ||
  die "guix describe lists no guix channel"
[[ "$guix_commit" =~ ^[0-9a-f]{40}$ ]] || die "not a Guix commit: '$guix_commit'"

if [[ -z "$item" ]]; then
  # The dry run prints the output path only when nothing has to be built.
  item=$(guix build --dry-run -L "$repo/channel" linux-thinkpad-p14s-gen1-amd) ||
    die "guix build --dry-run failed"
  [[ "$item" =~ $store_item_re && -e "$item" ]] ||
    die "the kernel is not built; this script never builds it"
fi

work=''
filling=0
cleanup() {
  if ((filling)); then
    rm -f "$out/kernel.nar.zst" "$out/kernel.json"
    ((out_existed)) || rmdir "$out" || true
  fi
  [[ -z "$work" ]] || rm -rf "$work"
}
trap cleanup EXIT
work=$(mktemp -d "${TMPDIR:-/tmp}/export-kernel.XXXXXX")
archive=$work/kernel.nar.zst

meta=$(guix repl -- "$repo/scripts/lib/export-nar.scm" "$item" "$archive") ||
  die "cannot export $item"
[[ -s "$archive" ]] || die "the export wrote no archive"
jq -es 'length == 1 and (.[0]
  | (.nar_hash | type == "string" and startswith("sha256:"))
    and (.nar_size | type == "number" and . > 0 and . == floor)
    and (.references | type == "array" and all(type == "string")))' \
  <<<"$meta" >/dev/null || die "the export printed invalid metadata"

sum=$(sha256sum "$archive")
size=$(stat -c %s "$archive")
jq -n --arg commit "$commit" --arg guix_commit "$guix_commit" \
  --arg store_path "$item" --arg archive_sha256 "${sum%% *}" \
  --argjson archive_size "$size" --argjson meta "$meta" '
  {commit: $commit, guix_commit: $guix_commit, store_path: $store_path,
   nar_hash: $meta.nar_hash, nar_size: $meta.nar_size,
   archive_sha256: $archive_sha256, archive_size: $archive_size,
   references: $meta.references}' >"$work/kernel.json"

filling=1
mkdir -p "$out"
mv "$archive" "$work/kernel.json" "$out/"
filling=0
