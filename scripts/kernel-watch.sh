#!/usr/bin/env bash
# Kernel release watch: compares %linux-version in linux.scm with kernel.org's
# releases.json and opens a GitHub issue (through gh) for a newer release of
# the packaged x.y series ("linux <x.y.z> available") and for the newest newer
# stable or longterm series ("linux series <a.b> available").  An issue with
# the exact same title, open or closed, suppresses a new one.  Prints
# "stable <x.y.z>" / "series <a.b>" for each release it found.  Only reads the
# repository; never runs update-linux.sh.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
scm="$repo/channel/thinkpad-p14s-gen1-amd/packages/linux.scm"
releases_url=${KERNEL_WATCH_RELEASES_URL:-https://www.kernel.org/releases.json}

die() {
  echo "error: $*" >&2
  exit 1
}

[[ -f "$scm" ]] || die "cannot read $scm"
current=$(sed -n 's/^(define %linux-version "\([^"]*\)")$/\1/p' "$scm")
[[ "$current" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] ||
  die "cannot read a numeric %linux-version from $scm"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

curl -fsSL --max-time 60 --connect-timeout 20 -o "$tmp/releases.json" "$releases_url" ||
  die "cannot fetch $releases_url"

# Prints "stable <x.y.z>" and/or "series <a.b> <note>" lines, or fails when
# there are no parsable stable or longterm releases.
plan=$(jq -r --arg cur "$current" '
  def ver: split(".") | map(tonumber);
  def pad: . + [0, 0, 0] | .[0:3];
  def gt($a; $b): ($a | pad) > ($b | pad);
  ($cur | ver) as $c
  | [ (.releases // [])[]
      | select((.moniker == "stable" or .moniker == "longterm")
               and (.version | type == "string")
               and (.version | test("^[0-9]+[.][0-9]+([.][0-9]+)?$")))
      | {v: (.version | ver), eol: (.iseol == true)} ] as $rel
  | if ($rel | length) == 0 then error("no parsable stable releases") else . end
  | ($rel | map(select(.v[0:2] == $c[0:2] and gt(.v; $c)) | .v) | sort | last) as $patch
  | ($rel | map(select(gt(.v[0:2]; $c[0:2])) | .v[0:2]) | unique | last) as $series
  | ($rel | map(select(.v[0:2] == $c[0:2])) ) as $own
  | (if $patch then "stable " + ($patch | map(tostring) | join(".")) else empty end),
    (if $series then
       "series " + ($series | map(tostring) | join(".")) + " "
       + (if ($own | length) == 0 then "not listed"
          elif ($own | any(.eol)) then "end of life" else "" end)
     else empty end)
' "$tmp/releases.json") || die "no usable stable releases in $releases_url"

[[ -n "$plan" ]] || exit 0

issues=$(gh issue list --state all --limit 100000 --json title --jq '.[].title') ||
  die "cannot list issues"

rc=0
while read -r kind version note; do
  case "$kind" in
    stable)
      title="linux $version available"
      body="kernel.org lists linux $version, newer than the packaged $current."
      ;;
    series)
      title="linux series $version available"
      body="kernel.org lists the stable series $version, newer than the packaged $current."
      case "$note" in
        "end of life") body+=" The packaged series is end of life." ;;
        "not listed") body+=" The packaged series is not listed in releases.json." ;;
      esac
      ;;
  esac
  echo "$kind $version"
  if ! printf '%s\n' "$issues" | command grep -qxF -- "$title"; then
    gh issue create --title "$title" --body "$body" >/dev/null || {
      echo "error: cannot create issue: $title" >&2
      rc=1
    }
  fi
done <<<"$plan"
exit "$rc"
