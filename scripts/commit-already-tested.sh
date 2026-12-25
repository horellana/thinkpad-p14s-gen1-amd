#!/usr/bin/env bash
# Usage: commit-already-tested.sh WORKFLOW_FILE COMMIT
# Prints "true" if a pull request run of the workflow already passed for this
# commit, else "false", with the reason on stderr.  Any doubt (bad input, API
# error, unexpected answer) is "false", so that the tests run; the exit status
# is always 0.  Needs gh, GH_TOKEN and GITHUB_REPOSITORY.
set -euo pipefail

# answer VALUE REASON: print the result and stop.
answer() {
  echo "$2" >&2
  echo "$1"
  exit 0
}

[[ $# -eq 2 ]] || answer false "usage: commit-already-tested.sh WORKFLOW_FILE COMMIT"
workflow=$1
commit=$2
repository=${GITHUB_REPOSITORY:-}
[[ "$workflow" =~ ^[A-Za-z0-9_.-]+$ ]] || answer false "malformed workflow file name"
[[ "$commit" =~ ^[0-9a-fA-F]{40}$ ]] || answer false "malformed commit"
[[ "$repository" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] ||
  answer false "missing or malformed GITHUB_REPOSITORY"

url="repos/$repository/actions/workflows/$workflow/runs?event=pull_request&head_sha=$commit&status=success&per_page=20"
runs=$(timeout 60 gh api "$url") || answer false "cannot list the runs of $workflow"

# The query already filters, but each run is checked again.  -s reads the whole
# answer, so that anything but one JSON document is rejected.
jq -e -s --arg sha "$commit" --arg path ".github/workflows/$workflow" '
  length == 1
  and (.[0].workflow_runs
       | type == "array"
         and any(.[]; .head_sha == $sha and .path == $path
                      and .event == "pull_request"
                      and .status == "completed" and .conclusion == "success"))
' <<<"$runs" >/dev/null || answer false "no passed pull request run of $workflow for $commit"

answer true "a pull request run of $workflow already passed for $commit"
