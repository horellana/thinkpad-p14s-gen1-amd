#!/usr/bin/env bats
# scripts/commit-already-tested.sh WORKFLOW_FILE COMMIT: did a pull request run
# of this workflow already pass for this commit? It prints exactly "true" or
# "false", always exits 0 and gives the reason on stderr; any doubt is "false",
# so that the tests run. The script asks GitHub with one "gh api" call under
# "timeout 60"; here gh and timeout are stubs from
# tests/fixtures/commit-already-tested. Offline.

# The jq filters are single-quoted on purpose; bats runs each test in a subshell.
# shellcheck disable=SC2016,SC2030,SC2031

bats_require_minimum_version 1.5.0

SHA=1111111111111111111111111111111111111111
OTHER_SHA=2222222222222222222222222222222222222222

setup() {
  load ../helpers/common
  common_setup
  FX="$REPO_ROOT/tests/fixtures/commit-already-tested"
  SCRIPT="$REPO_ROOT/scripts/commit-already-tested.sh"
  REAL_TIMEOUT=$(command -v timeout)
  export REAL_TIMEOUT
  export PATH="$FX/bin:$PATH"
  export GH_CALLS="$TEST_ROOT/gh.calls"
  export TIMEOUT_CALLS="$TEST_ROOT/timeout.calls"
  export GH_TOKEN=stub-token
  export GITHUB_REPOSITORY=owner/repo
  export GH_STUB_ANSWER="$TEST_ROOT/answer.json"
  unset GH_STUB_RC GH_STUB_HANG
  answer_runs .
}

teardown() {
  common_teardown
}

# answer_runs FILTER...: the API answers with one run per jq FILTER, each
# applied to the passed pull request run of $SHA (passed.json).
answer_runs() {
  local f
  for f in "$@"; do
    jq -c "$f" "$FX/passed.json" || return 1
  done | jq -s -c '{total_count: length, workflow_runs: .}' >"$GH_STUB_ANSWER"
}

# answer TEXT: the API answers with exactly TEXT.
answer() {
  printf '%s' "$1" >"$GH_STUB_ANSWER"
}

# lookup ARGS...: run the script. Fails first if it is missing, so that no
# "false" case can pass for that reason.
lookup() {
  [[ -x "$SCRIPT" ]] || {
    echo "scripts/commit-already-tested.sh does not exist or is not executable" >&2
    return 1
  }
  : >"$GH_CALLS"
  : >"$TIMEOUT_CALLS"
  run --separate-stderr "$SCRIPT" "$@"
}

# says VALUE [LABEL]: the last run printed exactly VALUE, exited 0 and gave a
# reason on stderr.
says() {
  if [[ "$status" -ne 0 || "$output" != "$1" || -z "$stderr" ]]; then
    printf '%s: want "%s" with exit 0 and a reason on stderr\n' "${2:-lookup}" "$1" >&2
    printf 'status=%s\nstdout=%s\nstderr=%s\nanswer=%s\n' \
      "$status" "$output" "$stderr" "$(head -c 600 "$GH_STUB_ANSWER")" >&2
    return 1
  fi
}

# control: the passed run gives "true". Every test of "false" starts here, so
# that a script that never says "true" cannot pass it.
control() {
  answer_runs .
  lookup ci.yml "$SHA"
  says true control
}

requests() { wc -l <"$GH_CALLS" | tr -d ' '; }

# assert_request REPOSITORY WORKFLOW COMMIT: exactly one gh api call, for the
# runs of that workflow and commit.
assert_request() {
  local url="repos/$1/actions/workflows/$2/runs?event=pull_request&head_sha=$3&status=success&per_page=20"
  local line
  [[ "$(requests)" -eq 1 ]] || { echo "want one request, got: $(cat "$GH_CALLS")" >&2; return 1; }
  line=$(cat "$GH_CALLS")
  [[ "$line " == "api "* && " $line " == *" $url "* ]] || {
    printf 'request: %s\nwanted endpoint: %s\n' "$line" "$url" >&2
    return 1
  }
}

# ---------------------------------------------------------------- contract

@test "CI-T284 one passed pull request run of the commit gives true" {
  lookup ci.yml "$SHA"
  says true
}

@test "CI-T284 the one request names repository, workflow, event and commit, under a 60 second timeout" {
  lookup ci.yml "$SHA"
  says true
  assert_request owner/repo ci.yml "$SHA"
  [[ "$(wc -l <"$TIMEOUT_CALLS" | tr -d ' ')" -eq 1 ]]
  line=$(cat "$TIMEOUT_CALLS")
  echo "timeout $line"
  [[ "$line" =~ ^(60|60s|1m)\ (.*/)?gh\ api\  ]]
}

@test "CI-T284 another repository, workflow and commit are asked for by name" {
  export GITHUB_REPOSITORY=some-one/other.repo_2
  answer_runs ".head_sha = \"$OTHER_SHA\" | .path = \".github/workflows/kernel-build.yml\""
  lookup kernel-build.yml "$OTHER_SHA"
  says true
  assert_request some-one/other.repo_2 kernel-build.yml "$OTHER_SHA"
}

# ---------------------------------------------------------------- run states

@test "CI-T285 a run that did not complete with success gives false" {
  control
  local filter bad=0
  for filter in \
    '.conclusion = "failure"' \
    '.conclusion = "cancelled"' \
    '.conclusion = "timed_out"' \
    '.conclusion = "skipped"' \
    '.conclusion = "neutral"' \
    '.conclusion = "action_required"' \
    '.conclusion = "startup_failure"' \
    '.conclusion = null' \
    'del(.conclusion)' \
    '.status = "in_progress" | .conclusion = null' \
    '.status = "in_progress"' \
    '.status = "queued"' \
    '.status = null' \
    'del(.status)'; do
    answer_runs "$filter"
    lookup ci.yml "$SHA"
    says false "run with $filter" || bad=1
  done
  [[ "$bad" -eq 0 ]]
}

# ---------------------------------------------------------------- other runs

@test "CI-T286 a passed run of another commit, event or workflow gives false" {
  control
  local filter bad=0
  for filter in \
    ".head_sha = \"$OTHER_SHA\"" \
    ".head_sha = \"${SHA:0:39}\"" \
    'del(.head_sha)' \
    '.event = "push"' \
    '.event = "workflow_dispatch"' \
    '.event = "pull_request_target"' \
    'del(.event)' \
    '.path = ".github/workflows/kernel-build.yml"' \
    '.path = ".github/workflows/old-ci.yml"' \
    '.path = ".github/workflows/ci.yml.disabled"' \
    '.path = "other/.github/workflows/ci.yml"' \
    'del(.path)'; do
    answer_runs "$filter"
    lookup ci.yml "$SHA"
    says false "run with $filter" || bad=1
  done
  [[ "$bad" -eq 0 ]]
}

@test "CI-T286 runs that only together match commit, event, workflow and success give false" {
  control
  answer_runs ".head_sha = \"$OTHER_SHA\"" '.event = "push"' \
    '.path = ".github/workflows/other.yml"' '.conclusion = "failure"'
  lookup ci.yml "$SHA"
  says false
}

# ---------------------------------------------------------------- how many runs

@test "CI-T287 no run at all gives false" {
  control
  answer '{"total_count":0,"workflow_runs":[]}'
  lookup ci.yml "$SHA"
  says false
}

@test "CI-T287 a failed and a passed run of the same commit give true in either order" {
  answer_runs '.conclusion = "failure"' .
  lookup ci.yml "$SHA"
  says true "failed then passed"
  answer_runs . '.conclusion = "failure"'
  lookup ci.yml "$SHA"
  says true "passed then failed"
}

# ---------------------------------------------------------------- unexpected answers

@test "CI-T288 an API error gives false" {
  control
  export GH_STUB_RC=1
  answer '{"message":"Not Found","documentation_url":"https://docs.github.com/rest","status":"404"}'
  lookup ci.yml "$SHA"
  says false "HTTP 404"
  answer ''
  lookup ci.yml "$SHA"
  says false "no answer"
  # even a body that reads like a passed run is not evidence when gh failed
  answer_runs .
  lookup ci.yml "$SHA"
  says false "failed gh with a passing body"
}

@test "CI-T288 a request that hangs is cut off and gives false" {
  control
  export GH_STUB_HANG=30
  local start=$SECONDS
  lookup ci.yml "$SHA"
  says false
  echo "took $((SECONDS - start)) s"
  ((SECONDS - start < 20))
  [[ "$(requests)" -eq 1 ]]
}

@test "CI-T288 an answer that is empty, not JSON or of another shape gives false" {
  control
  local run passed text bad=0
  run=$(jq -c . "$FX/passed.json")
  passed="{\"total_count\":1,\"workflow_runs\":[$run]}"
  for text in \
    '' \
    $'\n' \
    '<!DOCTYPE html><html><body>success</body></html>' \
    'true' \
    '"true"' \
    'null' \
    '1' \
    '{}' \
    '[]' \
    "$run" \
    "[$run]" \
    "[$passed]" \
    "{\"runs\":[$run]}" \
    "{\"workflow_runs\":$run}" \
    "{\"workflow_runs\":{\"first\":$run}}" \
    '{"workflow_runs":null}' \
    '{"workflow_runs":true}' \
    '{"workflow_runs":"success"}' \
    '{"workflow_runs":[true]}' \
    '{"workflow_runs":[null]}' \
    "${passed:0:${#passed}-2}" \
    "$passed<html>"; do
    answer "$text"
    lookup ci.yml "$SHA"
    says false "answer ${text:0:80}" || bad=1
  done
  [[ "$bad" -eq 0 ]]
}

# ---------------------------------------------------------------- bad input

# refused LABEL ARGS...: the script says "false" without asking GitHub.
refused() {
  local label=$1
  shift
  lookup "$@"
  says false "$label" || return 1
  if [[ "$(requests)" -ne 0 ]]; then
    echo "$label: requests: $(cat "$GH_CALLS")" >&2
    return 1
  fi
}

@test "CI-T289 missing or malformed arguments give false and no request" {
  control
  local bad=0 arg
  refused "no arguments" || bad=1
  refused "one argument" ci.yml || bad=1
  refused "three arguments" ci.yml "$SHA" extra || bad=1
  for arg in '' '.github/workflows/ci.yml' '../ci.yml' 'ci.yml/runs' 'ci.yml?per_page=1' \
    'ci.yml&x=1' 'ci .yml'; do
    refused "workflow '$arg'" "$arg" "$SHA" || bad=1
  done
  for arg in '' master HEAD "${SHA:0:7}" "${SHA:0:39}" "${SHA}1" "${SHA:0:39}g" \
    "$SHA&status=failure" "$SHA " "$SHA"$'\n'"$OTHER_SHA"; do
    refused "commit '$arg'" ci.yml "$arg" || bad=1
  done
  [[ "$bad" -eq 0 ]]
}

@test "CI-T289 a missing or malformed repository gives false and no request" {
  control
  local bad=0 repo
  for repo in '' repo owner/ /repo owner/repo/extra 'owner/re po' 'owner/repo?x=1' \
    'owner/repo&x' $'owner/repo\nother/repo'; do
    export GITHUB_REPOSITORY=$repo
    refused "repository '$repo'" ci.yml "$SHA" || bad=1
  done
  unset GITHUB_REPOSITORY
  refused "repository unset" ci.yml "$SHA" || bad=1
  [[ "$bad" -eq 0 ]]
}

@test "CI-T289 without gh the script says false and exits 0" {
  control
  # every program on PATH except gh
  local nogh="$TEST_ROOT/no-gh" dir
  local -a dirs
  mkdir -p "$nogh"
  IFS=: read -r -a dirs <<<"$PATH"
  for dir in "${dirs[@]}"; do
    [[ "$dir" != "$FX/bin" && -d "$dir" ]] || continue
    # names already linked from an earlier directory fail and are kept
    find "$dir/" -mindepth 1 -maxdepth 1 ! -name gh -print0 |
      xargs -0 -r ln -s -t "$nogh" 2>/dev/null || true
  done
  PATH="$nogh" run ! command -v gh
  PATH="$nogh" lookup ci.yml "$SHA"
  says false "no gh"
}
