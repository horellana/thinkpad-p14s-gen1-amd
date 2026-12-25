#!/usr/bin/env bats
# scripts/wait-for-artifact.sh NAME: waits until the API lists the artifact NAME
# of this run (GITHUB_REPOSITORY, GITHUB_RUN_ID), so that a deployment does not
# look for it too early. Against a fake API behind gh and curl
# (tests/fixtures/workflows/api); sleeping takes no real time but is counted.

# status, output and stderr are set by run in the helpers of the same test.
# shellcheck disable=SC2030,SC2031,SC2154

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  common_setup
  SCRIPT="$REPO_ROOT/scripts/wait-for-artifact.sh"
  export SIM_FIXTURES="$REPO_ROOT/tests/fixtures/workflows/sim"
  export SIM="$TEST_ROOT/sim" SIM_JOB=publish SIM_JOBDIR="$TEST_ROOT/job"
  export SIM_JOB_LIMIT=1800
  mkdir -p "$SIM" "$SIM_JOBDIR"
  echo 0 >"$SIM_JOBDIR/clock"
  : >"$SIM/log"
  export API_SOURCE="$REPO_ROOT/tests/fixtures/workflows/api/answers"
  export API_ANSWERS="$TEST_ROOT/answers" API_LOG="$TEST_ROOT/api.log"
  mkdir "$API_ANSWERS"
  : >"$API_LOG"
  export API_TOKEN=ghs_UnitToken GH_TOKEN=ghs_UnitToken GITHUB_TOKEN=ghs_UnitToken
  export GITHUB_REPOSITORY=owner/repo GITHUB_RUN_ID=4242
  export GITHUB_API_URL=https://api.github.com
  # a real limit on the whole script, found before the fake timeout is on PATH
  REAL_TIMEOUT=$(command -v timeout)
  export PATH="$REPO_ROOT/tests/fixtures/workflows/api:$SIM_FIXTURES/bin:$PATH"
}

teardown() {
  common_teardown
}

# answer N KIND [LINE...]: the Nth answer of the API (see api/answers).
answer() {
  local file="$API_ANSWERS/$1.$2"
  shift 2
  : >"$file"
  (($# == 0)) || printf '%s\n' "$@" >"$file"
}

# again: forget the requests, the clock and the answers.
again() {
  : >"$API_LOG"
  echo 0 >"$SIM_JOBDIR/clock"
  rm -rf "${API_ANSWERS:?}"
  mkdir "$API_ANSWERS"
}

# wait_for ARGS...: run the script. Fails first if it is missing, so that "must
# fail" cases cannot pass for that reason.
wait_for() {
  [[ -x "$SCRIPT" ]] || {
    echo "scripts/wait-for-artifact.sh does not exist or is not executable" >&2
    return 1
  }
  run --separate-stderr env BASH_ENV="$SIM_FIXTURES/bash-env" "$REAL_TIMEOUT" 60 "$SCRIPT" "$@"
  echo "status=$status"
  echo "stderr: $stderr"
  echo "requests:"
  cat "$API_LOG"
}

requests() { wc -l <"$API_LOG" | tr -d ' '; }
elapsed() { cat "$SIM_JOBDIR/clock"; }

# Every request was for the artifacts of this run, carried the job's token and
# had a time limit of its own.
assert_requests_sound() {
  local limit token url _
  (($(requests) > 0))
  while IFS=$'\t' read -r limit token url _; do
    [[ "$url" =~ ^repos/owner/repo/actions/runs/4242/artifacts(\?.*)?$ ]] ||
      { echo "not this run's artifacts: $url" >&2; return 1; }
    [[ "$token" == yes ]] || { echo "without the token: $url" >&2; return 1; }
    if [[ "$limit" == none ]] || ((limit > 60)); then
      echo "time limit of a request: $limit" >&2
      return 1
    fi
  done <"$API_LOG"
}

# The script gave up, by itself and in about two minutes.
assert_gave_up() {
  [[ "$status" -ne 0 && "$status" -ne 124 && "$status" -ne 99 ]] ||
    { echo "status $status" >&2; return 1; }
  [[ -n "$stderr" ]]
  (($(elapsed) >= 90 && $(elapsed) <= 180)) ||
    { echo "gave up after $(elapsed) s" >&2; return 1; }
}

@test "CI-T400b an artifact that is listed at once is not waited for" {
  answer 1 list "github-pages false"
  wait_for github-pages
  [[ "$status" -eq 0 ]]
  [[ "$(requests)" -eq 1 ]]
  [[ "$(elapsed)" -eq 0 ]]
  assert_requests_sound
}

@test "CI-T400b an artifact that is listed later is waited for, asking every few seconds" {
  answer 1 list
  answer 2 list
  answer 3 list "kernel false"
  answer 4 list "kernel false" "github-pages false"
  wait_for github-pages
  [[ "$status" -eq 0 ]]
  [[ "$(requests)" -eq 4 ]]
  assert_requests_sound
  # a few seconds between two requests
  awk -F '\t' 'NR > 1 && ($4 - last < 1 || $4 - last > 20) { bad = 1 }
    { last = $4 } END { exit bad }' "$API_LOG"
}

@test "CI-T400b an artifact that never appears is an error after about two minutes" {
  answer 1 list
  wait_for github-pages
  assert_gave_up
  [[ "$stderr" == *github-pages* ]]
  (($(requests) >= 8))
  assert_requests_sound
}

@test "CI-T400b failing and unusable answers are asked again" {
  answer 1 error
  answer 2 body
  answer 3 body '<html>Bad gateway</html>'
  answer 4 body '{"total_count": 1, "artifacts": [{"name": "github-pages"'
  answer 5 body '{}'
  answer 6 body '{"total_count": 1, "artifacts": null}'
  answer 7 body '{"total_count": 1, "artifacts": "github-pages"}'
  answer 8 body '{"message": "Not Found", "name": "github-pages"}'
  answer 9 hang
  answer 10 list "github-pages false"
  wait_for github-pages
  [[ "$status" -eq 0 ]]
  [[ "$(requests)" -eq 10 ]]
  assert_requests_sound
}

@test "CI-T400b an API that only fails is an error after about two minutes" {
  answer 1 error
  wait_for github-pages
  assert_gave_up
  assert_requests_sound
}

@test "CI-T400b only the artifact of that exact name counts" {
  answer 1 list "github-pages-old false" "my-github-pages false" "kernel false" "GitHub-Pages false"
  wait_for github-pages
  assert_gave_up
  # and the script waits for the name it is given
  again
  answer 1 list "github-pages false"
  answer 2 list "github-pages false" "kernel false"
  wait_for kernel
  [[ "$status" -eq 0 ]]
  [[ "$(requests)" -eq 2 ]]
}

@test "CI-T400b an expired artifact does not count" {
  answer 1 list "github-pages true"
  wait_for github-pages
  assert_gave_up
  again
  answer 1 list "github-pages true"
  answer 2 list "github-pages true" "github-pages false"
  wait_for github-pages
  [[ "$status" -eq 0 ]]
  [[ "$(requests)" -eq 2 ]]
}

@test "CI-T400b no name, an empty one or a second argument is a usage error, and nothing is asked" {
  answer 1 list "github-pages false"
  wait_for
  [[ "$status" -eq 2 && -n "$stderr" ]]
  wait_for ''
  [[ "$status" -eq 2 ]]
  wait_for github-pages kernel
  [[ "$status" -eq 2 ]]
  [[ "$(requests)" -eq 0 ]]
}

@test "CI-T400b without the repository or the run it fails and asks nothing" {
  answer 1 list "github-pages false"
  local var saved
  for var in GITHUB_REPOSITORY GITHUB_RUN_ID; do
    saved=${!var}
    unset "$var"
    wait_for github-pages
    [[ "$status" -ne 0 && -n "$stderr" ]]
    export "$var=$saved"
  done
  [[ "$(requests)" -eq 0 ]]
}
