#!/usr/bin/env bash
# Usage: report-kernel-run.sh
# What the job report of kernel-update.yml tells report-kernel-update.sh about
# the run.  NEEDS is toJSON(needs) of that job.  The output blocked of prepare
# is blocked.txt of prepare-kernel-update.sh, if it wrote one: the blocked
# series is reported whatever else happened.  Then either the first job that failed or was
# cancelled is reported, or the issues up to the version that master has are
# resolved.
set -euo pipefail

(($# == 0)) || { echo "usage: ${0##*/}" >&2; exit 2; }
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
report=$repo/scripts/report-kernel-update.sh
url=$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID

needs() { jq -r "$1 // \"\"" <<<"$NEEDS"; } # JQ_PATH

status=$(needs .plan.outputs.status)
# unknown when the check itself failed
status=${status:-maintained}
rc=0

blocked=''
lost=$(needs .prepare.outputs.blocked)
if [[ -n "$lost" ]]; then
  blocked=${lost%%$'\n'*}
  file=$(mktemp)
  trap 'rm -f "$file"' EXIT
  printf '%s\n' "$lost" >"$file"
  "$report" stopped "$blocked" prepare "$url" "$status" "$file" || rc=1
fi

step=$(jq -r '. as $needs
  | first(("plan", "prepare", "commit", "test", "build", "confirm", "publish", "advance")
          | select($needs[.].result | IN("failure", "cancelled"))) // ""' <<<"$NEEDS")
if [[ -n "$step" ]]; then
  version=$(needs .commit.outputs.version)
  if [[ -z "$version" ]]; then
    # the one that was tried: the first candidate that is not blocked
    read -ra candidates <<<"$(needs .plan.outputs.candidates)"
    for candidate in "${candidates[@]}"; do
      if [[ "$candidate" != "$blocked" ]]; then
        version=$candidate
        break
      fi
    done
  fi
  "$report" stopped "${version:--}" "$step" "$url" "$status" || rc=1
else
  if [[ "$(needs .advance.result)" == success ]]; then
    version=$(needs .commit.outputs.version)
  else
    version=$(needs .plan.outputs.packaged)
  fi
  "$report" resolved "$version" || rc=1
fi
exit "$rc"
