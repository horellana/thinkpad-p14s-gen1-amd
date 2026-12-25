#!/usr/bin/env bash
# Usage: wait-for-artifact.sh NAME
# Waits until the API lists the unexpired artifact NAME among those of this run
# (GITHUB_REPOSITORY, GITHUB_RUN_ID; gh with GH_TOKEN): actions/deploy-pages
# fails if it looks for the uploaded site too early.  Gives up after about two
# minutes.  Exit 0 listed, 1 not listed, 2 usage.
set -euo pipefail

die() {
  echo "wait-for-artifact: $*" >&2
  exit 1
}

if (($# != 1)) || [[ ! $1 =~ ^[A-Za-z0-9._-]+$ ]]; then
  echo "usage: ${0##*/} NAME" >&2
  exit 2
fi
name=$1
[[ ${GITHUB_REPOSITORY:-} =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "GITHUB_REPOSITORY is not set"
[[ ${GITHUB_RUN_ID:-} =~ ^[0-9]+$ ]] || die "GITHUB_RUN_ID is not set"
url="repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/artifacts?name=$name&per_page=100"

deadline=$((SECONDS + 120))
while :; do
  # an answer that is not a list of artifacts is asked again
  if list=$(timeout -k 10 60 gh api "$url") &&
    jq -es --arg name "$name" \
      'length == 1 and any(.[0].artifacts[]; .name == $name and .expired == false)' \
      <<<"$list" >/dev/null 2>&1; then
    exit 0
  fi
  ((SECONDS < deadline)) || die "the artifact $name is not listed"
  sleep 5
done
