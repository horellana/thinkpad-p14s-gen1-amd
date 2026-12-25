#!/usr/bin/env bash
# Usage: advance-channel.sh BUNDLE COMMIT REMOTE
# Pushes COMMIT, taken from BUNDLE, to master of REMOTE (a URL or a remote of
# this checkout).  Only as a fast-forward from its only parent, never forced,
# and nothing else is pushed.  Exit 0 when master is COMMIT, also if it already
# was; 1 on failure, 2 on usage, 4 when master is not where COMMIT expects it.
set -euo pipefail
export LC_ALL=C GIT_NO_REPLACE_OBJECTS=1 GIT_TERMINAL_PROMPT=0

die() {
  echo "error: $*" >&2
  exit 1
}

moved() {
  echo "error: master moved: it is $1, not the parent $parent" >&2
  exit 4
}

if (($# != 3)) || [[ ! $2 =~ ^[0-9a-f]{40}$ ]]; then
  echo "usage: ${0##*/} BUNDLE COMMIT REMOTE" >&2
  exit 2
fi
bundle=$(realpath -m -- "$1")
commit=$2 remote=$3
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
g() { git -C "$repo" -c core.hooksPath=/dev/null "$@"; }

# Prints the id of the remote's master, or nothing if it has none.
remote_master() {
  local refs
  refs=$(timeout 60 git -C "$repo" ls-remote -- "$remote" refs/heads/master) || return 1
  awk '$2 == "refs/heads/master" { print $1 }' <<<"$refs"
}

heads=$(g bundle list-heads "$bundle") || die "cannot read the bundle $bundle"
[[ $heads == "$commit refs/heads/kernel-update" ]] ||
  die "the bundle does not hold just $commit"
# only adds the objects; no ref of the checkout changes
g bundle unbundle "$bundle" >/dev/null || die "cannot unpack $bundle"
read -r _ parent rest <<<"$(g rev-list --parents -n 1 "$commit")"
[[ -n "$parent" && -z "$rest" ]] || die "$commit does not have exactly one parent"

master=$(remote_master) || die "cannot read master of $remote"
[[ "$master" != "$commit" ]] || exit 0
[[ -n "$master" ]] || die "$remote has no master"
[[ "$master" == "$parent" ]] || moved "$master"

if ! timeout 120 git -C "$repo" -c core.hooksPath=/dev/null \
  push --quiet --no-follow-tags -- "$remote" "$commit:refs/heads/master" >&2; then
  # master tells why: the push may have arrived, or somebody else's did first
  master=$(remote_master) || die "cannot push to $remote"
  [[ "$master" != "$commit" ]] || exit 0
  [[ -z "$master" || "$master" == "$parent" ]] || moved "$master"
  die "cannot push to $remote"
fi
