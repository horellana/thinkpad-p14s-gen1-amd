#!/usr/bin/env bash
# Usage: newest-guix.sh OUT_DIR [COMMIT]
# Pin Guix to COMMIT, or to the current refs/heads/master of the channel in
# ci/channels.lock (NEWEST_GUIX_LOCK).  Writes to OUT_DIR, which must be absent
# or empty: commit, channels.scm (the lock with only the commit replaced) and
# bin/guix, which runs guix through "time-machine" with that channels file.
# Prints the commit.  Exit status: 0, 1 on failure, 2 on bad arguments.
set -euo pipefail
export LC_ALL=C

die() {
  echo "error: $*" >&2
  exit 1
}

usage() {
  echo "usage: newest-guix.sh OUT_DIR [COMMIT]" >&2
  exit 2
}

if (($# < 1 || $# > 2)) || [[ -z "$1" ]]; then usage; fi
# The commit ends up in Scheme code: nothing but a full hash is accepted.
(($# == 1)) || [[ "$2" =~ ^[0-9a-f]{40}$ ]] || usage
out=$1
commit=${2:-}

existed=0
if [[ -e "$out" || -L "$out" ]]; then
  existed=1
  [[ -d "$out" ]] || die "$out is not a directory"
  entries=$(ls -A -- "$out") || die "cannot read $out"
  [[ -z "$entries" ]] || die "$out is not empty"
fi

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
lock=${NEWEST_GUIX_LOCK:-$repo/ci/channels.lock}
[[ -f "$lock" && -r "$lock" ]] || die "cannot read $lock"
# Two matches make two lines, which these patterns reject.
pin=$(command grep -oE '\(commit [^)]*\)' -- "$lock" || true)
[[ "$pin" =~ ^\(commit\ \"([0-9a-f]{40})\"\)$ ]] ||
  die "$lock does not pin exactly one commit"
pinned=${BASH_REMATCH[1]}

guix=$(command -v guix) || die "guix not found"
guix=$(realpath -s -- "$guix")

if [[ -z "$commit" ]]; then
  url=$(command grep -oE '\(url "[^"]*"\)' -- "$lock" || true)
  [[ "$url" =~ ^\(url\ \"([^\"]+)\"\)$ ]] || die "$lock does not name exactly one URL"
  url=${BASH_REMATCH[1]}
  # The x keeps the trailing newlines, so that extra lines are seen.
  answer=$(timeout -k 10 120 git ls-remote -- "$url" refs/heads/master && printf x) ||
    die "cannot ask $url for its master branch"
  tail=$'\trefs/heads/master\n'
  [[ "${answer%x}" =~ ^([0-9a-f]{40})"$tail"$ ]] ||
    die "unexpected answer from $url"
  commit=${BASH_REMATCH[1]}
fi

# Leave nothing behind if writing fails.
cleanup() {
  rm -rf -- "${out:?}/bin" "$out/commit" "$out/channels.scm"
  ((existed)) || rmdir -- "$out" || true
}
trap cleanup EXIT

mkdir -p -- "$out/bin"
printf '%s\n' "$commit" >"$out/commit"
sed "s/(commit \"$pinned\")/(commit \"$commit\")/" -- "$lock" >"$out/channels.scm"
channels=$(realpath -- "$out/channels.scm")
# shellcheck disable=SC2016 # "$@" is for the wrapper to expand.
printf '#!/usr/bin/env bash\nexec %q time-machine -C %q -- "$@"\n' \
  "$guix" "$channels" >"$out/bin/guix"
chmod 755 "$out/bin/guix"

trap - EXIT
printf '%s\n' "$commit"
