#!/usr/bin/env bash
# Usage: checkout-kernel-update.sh BUNDLE COMMIT
# Checks out COMMIT, taken from BUNDLE.  The bundle must hold just that commit,
# and its only parent must be the commit that is checked out.
set -euo pipefail
export LC_ALL=C GIT_NO_REPLACE_OBJECTS=1

die() {
  echo "error: $*" >&2
  exit 1
}

if (($# != 2)) || [[ ! $2 =~ ^[0-9a-f]{40}$ ]]; then
  echo "usage: ${0##*/} BUNDLE COMMIT" >&2
  exit 2
fi
bundle=$(realpath -m -- "$1")
commit=$2
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
g() { git -C "$repo" -c core.hooksPath=/dev/null "$@"; }

heads=$(g bundle list-heads "$bundle") || die "cannot read the bundle $bundle"
[[ $heads == "$commit refs/heads/kernel-update" ]] ||
  die "the bundle does not hold just $commit"
g bundle unbundle "$bundle" >/dev/null || die "cannot unpack $bundle"
base=$(g rev-parse HEAD)
[[ $(g rev-list --parents -n 1 "$commit") == "$commit $base" ]] ||
  die "$commit is not a child of $base"
g checkout --quiet --detach "$commit"
