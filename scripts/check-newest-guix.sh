#!/usr/bin/env bash
# Usage: check-newest-guix.sh SITE_URL
# Asks the substitute site for this checkout's kernel as Guix's newest commit
# computes it.  Prints "commit=..." and "missing=true" when the site answers 404,
# or "missing=false" when it answers that kernel's narinfo.  Anything else fails:
# a doubt must not start a build.  Needs guix and its daemon, git and curl.
set -euo pipefail

die() {
  echo "check-newest-guix: $*" >&2
  exit 1
}

[[ $# -eq 1 && "$1" =~ ^https:// ]] || die "usage: scripts/check-newest-guix.sh SITE_URL"
site_url=${1%/}
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

work=''
trap '[[ -z "$work" ]] || rm -rf "$work"' EXIT
work=$(mktemp -d "${TMPDIR:-/tmp}/check-newest-guix.XXXXXX")

commit=$("$repo/scripts/newest-guix.sh" "$work/guix")
path=$("$work/guix/bin/guix" repl -L "$repo/channel" -- "$repo/scripts/lib/expected-kernel.scm") ||
  die "cannot compute the kernel's path with Guix $commit"
[[ "$path" =~ ^/gnu/store/([0-9a-df-np-sv-z]{32})-linux-thinkpad-p14s-gen1-amd-[0-9]+(\.[0-9]+)*$ ]] ||
  die "not a kernel path: '$path'"
url=$site_url/${BASH_REMATCH[1]}.narinfo

code=$(curl --silent --show-error --globoff --proto =https \
  --connect-timeout 20 --max-time 60 --max-filesize 65536 \
  --output "$work/narinfo" --write-out '%{http_code}' "$url") || die "cannot ask for $url"
case $code in
  404) missing=true ;;
  200)
    [[ "$(command grep -a '^StorePath:' "$work/narinfo")" == "StorePath: $path" ]] ||
      die "$url is not the narinfo of $path"
    missing=false
    ;;
  *) die "$url answered $code" ;;
esac
printf 'commit=%s\nmissing=%s\n' "$commit" "$missing"
