#!/usr/bin/env bash
# Usage: wait-for-narinfo.sh SITE_URL STORE_PATH NAR_HASH
# Waits until the site serves the narinfo of STORE_PATH with exactly that path
# and NAR_HASH, so that the channel never names a kernel that is not offered.
# Gives up after 15 minutes.  Exit 0 served, 1 not served, 2 usage.
set -euo pipefail

die() {
  echo "wait-for-narinfo: $*" >&2
  exit 1
}

store_re='^/gnu/store/([0-9a-df-np-sv-z]{32})-linux-thinkpad-p14s-gen1-amd-[0-9]+(\.[0-9]+)*$'
if (($# != 3)) || [[ ! $1 =~ ^https:// || ! $3 =~ ^sha256:[0-9a-df-np-sv-z]{52}$ ||
  ! $2 =~ $store_re ]]; then
  echo "usage: ${0##*/} SITE_URL STORE_PATH NAR_HASH" >&2
  exit 2
fi
site=${1%/} store_path=$2 nar_hash=$3
[[ $store_path =~ $store_re ]]
url=$site/${BASH_REMATCH[1]}.narinfo

narinfo=$(mktemp)
trap 'rm -f "$narinfo"' EXIT

# field NAME: the value of the only NAME line of the narinfo.
field() {
  [[ "$(command grep -c "^$1:" "$narinfo")" -eq 1 ]] && sed -n "s/^$1: //p" "$narinfo"
}

# A deployment takes a while to appear.
deadline=$((SECONDS + 900))
while :; do
  if curl --silent --show-error --fail --globoff --proto "=https" \
    --connect-timeout 20 --max-time 60 --max-filesize 65536 \
    --output "$narinfo" "$url" &&
    [[ "$(field StorePath)" == "$store_path" && "$(field NarHash)" == "$nar_hash" ]]; then
    exit 0
  fi
  ((SECONDS < deadline)) || die "$url does not offer $store_path with $nar_hash"
  sleep 15
done
