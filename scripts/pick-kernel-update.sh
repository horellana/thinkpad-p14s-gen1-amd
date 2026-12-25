#!/usr/bin/env bash
# Says which kernel release an automatic update should try, from kernel.org's
# releases.json and %linux-version in linux.scm.  Prints "packaged <v>",
# "status maintained|ended|unlisted" (the packaged x.y series) and up to two
# "candidate series|point <v>" lines, in the order to try.  Exits 0 also when
# there is no candidate.  Only reads the repository.
#
# Candidates: the newest release of the packaged series, and the newest release
# of a newer series that has not ended.  A series without a point release is
# taken only if no other exists and the packaged one has ended.  Versions in the
# skip list are never offered; a series listed in KERNEL_UPDATE_FAILED_VERSIONS
# (separated by white space) gives way to a pending point release.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
scm="$repo/channel/thinkpad-p14s-gen1-amd/packages/linux.scm"
releases_url=${KERNEL_UPDATE_RELEASES_URL:-https://www.kernel.org/releases.json}
skip_file=${KERNEL_UPDATE_SKIP_FILE:-$repo/ci/skipped-kernel-versions.txt}

die() {
  echo "error: $*" >&2
  exit 1
}

(($# == 0)) || {
  echo "Usage: ${0##*/}" >&2
  exit 2
}

[[ -f "$scm" && -r "$scm" ]] || die "cannot read $scm"
current=$(sed -n 's/^(define %linux-version "\([^"]*\)")$/\1/p' "$scm")
[[ -f "$skip_file" && -r "$skip_file" ]] || die "cannot read $skip_file"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

curl -fsSL --max-time 60 --connect-timeout 20 --max-filesize 1M \
  -o "$tmp/releases.json" "$releases_url" || die "cannot fetch $releases_url"

# The list is untrusted: only exact x.y or x.y.z strings get through.
plan=$(jq -rs --arg cur "$current" --rawfile skip_text "$skip_file" \
  --arg failed_text "${KERNEL_UPDATE_FAILED_VERSIONS:-}" '
  def valid: type == "string"
    and test("\\A[1-9][0-9]{0,3}[.](0|[1-9][0-9]{0,3})([.][1-9][0-9]{0,3})?\\z");
  def checked($where):
    if valid then . else error("malformed version in \($where): \(tojson)") end;
  # [x, y, z], with z = 0 for a release x.y
  def num: split(".") | map(tonumber) | . + [0] | .[0:3];

  [ $skip_text | split("\n")[]
    | sub("#.*"; "") | sub("\\A[ \t\r]+"; "") | sub("[ \t\r]+\\z"; "")
    | select(. != "") | checked("the skip list") ] as $skip
  | [ $failed_text | splits("[ \t\r\n]+")
      | select(. != "") | checked("KERNEL_UPDATE_FAILED_VERSIONS") ] as $failed
  | ($cur | checked("%linux-version") | num) as $c
  | if length != 1 or (.[0].releases | type) != "array"
    then error("not a release list") else .[0].releases end
  | [ .[]
      | select(type == "object"
               and (.moniker | IN("stable", "longterm", "mainline"))
               and (.version | valid))
      | {version, n: (.version | num), eol: (.iseol == true)} ] as $all
  | if $all == [] then error("no usable release") else . end
  | ($all | map(select(.n[0:2] == $c[0:2]))) as $own
  | (if $own == [] then "unlisted"
     elif any($own[]; .eol) then "ended"
     else "maintained" end) as $status
  | ($all | map(select(.version | IN($skip[]) | not))) as $wanted
  | ($wanted | map(select(.n[0:2] == $c[0:2] and .n > $c)) | max_by(.n)) as $point
  | ($wanted | map(select(.n[0:2] > $c[0:2] and (.eol | not)))) as $newer
  | ($newer | map(select(.n[2] > 0))) as $pointed
  | (if $pointed != [] then $pointed
     elif $status != "maintained" then $newer
     else [] end | max_by(.n)) as $series
  | "packaged \($cur)",
    "status \($status)",
    (if $series == null or ($point != null and ($series.version | IN($failed[])))
     then empty else "candidate series \($series.version)" end),
    (if $point then "candidate point \($point.version)" else empty end)
' "$tmp/releases.json") || die "no usable release list in $releases_url"

printf '%s\n' "$plan"
