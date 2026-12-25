#!/usr/bin/env bats
# scripts/report-kernel-update.sh: tells the maintainer, through GitHub issues,
# that an automatic kernel update stopped.
#   stopped VERSION|- STEP RUN_URL maintained|ended|unlisted [LOST_FILE]
#   resolved VERSION
#   failed
# Driven against the gh stub in tests/fixtures/kernel-update/gh, which knows the
# author of each issue: the repository is public and anybody can open one, so
# only those of the workflow's own account (app/github-actions) count.  Offline.

# status, output and stderr are set by run in the helpers of the same test.
# shellcheck disable=SC2030,SC2031

bats_require_minimum_version 1.5.0

RUN_URL=https://github.com/stub/stub/actions/runs/4242
BOT=app/github-actions

setup() {
  load ../helpers/common
  common_setup
  export STUB_LOG="$TEST_ROOT/stub.log"
  : >"$STUB_LOG"
  export PATH="$REPO_ROOT/tests/fixtures/kernel-update/gh:$PATH"
  export GH_STUB_ISSUES="$TEST_ROOT/issues.tsv"
  : >"$GH_STUB_ISSUES"
  export GH_TOKEN=stub-token
  unset GH_STUB_FAIL GH_STUB_FAIL_CLOSE
  SCRIPT="$REPO_ROOT/scripts/report-kernel-update.sh"
}

teardown() {
  common_teardown
}

# report ARGS...: run the script.  Fails first if it is missing, so that "must
# fail" cases cannot pass for that reason.
report() {
  [[ -x "$SCRIPT" ]] || {
    echo "scripts/report-kernel-update.sh does not exist or is not executable" >&2
    return 1
  }
  cd "$TEST_ROOT" || return 1
  run --separate-stderr timeout 60 "$SCRIPT" "$@"
  echo "args: $*"
  echo "status=$status"
  echo "stdout: $output"
  echo "stderr: $stderr"
}

# stopped VERSION [STATUS [STEP [LOST_FILE]]]: a successful "stopped" report.
stopped() {
  report stopped "$1" "${3:-build}" "$RUN_URL" "${2:-maintained}" ${4:+"$4"}
  [[ "$status" -eq 0 ]]
  [[ -z "$output" ]]
}

resolved() {
  report resolved "$1"
  [[ "$status" -eq 0 ]]
  [[ -z "$output" ]]
}

# add_issue STATE NUMBER TITLE [AUTHOR]
add_issue() {
  printf '%s\t%s\t%s\t%s\t\n' "$1" "$2" "$3" "${4:-$BOT}" >>"$GH_STUB_ISSUES"
}

issue_count() { wc -l <"$GH_STUB_ISSUES" | tr -d ' '; }
state_of() { awk -F '\t' -v n="$1" '$2 == n { print $1 }' "$GH_STUB_ISSUES"; }
# numbers STATE: the numbers of the issues in that state, on one line.
numbers() {
  awk -F '\t' -v s="$1" '$1 == s { printf "%s%s", sep, $2; sep = " " }' "$GH_STUB_ISSUES"
}
titles() { awk -F '\t' '{ print $3 }' "$GH_STUB_ISSUES"; }
# body_of TITLE: the body of the newest issue with that title.
body_of() {
  awk -F '\t' -v t="$1" '$3 == t { b = $5 } END { print b }' "$GH_STUB_ISSUES" |
    sed 's/\\n/\n/g'
}
gh_writes() { command grep -cE '^gh issue (create|close)' "$STUB_LOG" || true; }

lost_file() {
  printf 'lost %s\n' "$@" >"$TEST_ROOT/lost.txt"
  echo "$TEST_ROOT/lost.txt"
}

# ---------------------------------------------------------------- stopped

@test "CI-T382 a new failure opens one issue with the version, the step and the run" {
  stopped 7.3.12 maintained confirm
  [[ "$(issue_count)" -eq 1 ]]
  [[ "$(titles)" == "linux 7.3.12 update stopped" ]]
  local body
  body=$(body_of "linux 7.3.12 update stopped")
  echo "body: $body"
  [[ "$body" == *7.3.12* ]]
  [[ "$body" == *confirm* ]]
  [[ "$body" == *"$RUN_URL"* ]]
}

@test "CI-T383 the same version failing again opens no second issue, whatever the step" {
  stopped 7.3.12 maintained build
  stopped 7.3.12 maintained build
  stopped 7.3.12 maintained publish
  [[ "$(issue_count)" -eq 1 ]]
  # control: another version still gets its own
  stopped 7.3.13
  [[ "$(issue_count)" -eq 2 ]]
}

@test "CI-T383 an issue that was closed does not silence the next failure" {
  add_issue closed 1 "linux 7.3.12 update stopped"
  stopped 7.3.12
  [[ "$(issue_count)" -eq 2 ]]
  [[ "$(titles | sort -u)" == "linux 7.3.12 update stopped" ]]
  [[ "$(numbers open)" == 2 ]]
}

@test "CI-T384 lost options open one issue for the series, listing them" {
  stopped 7.4.1 maintained prepare "$(lost_file 'CONFIG_ALPHA gone' 'CONFIG_BETA off')"
  [[ "$(titles)" == "linux series 7.4 update stopped" ]]
  local body
  body=$(body_of "linux series 7.4 update stopped")
  echo "body: $body"
  [[ "$body" == *CONFIG_ALPHA* ]]
  [[ "$body" == *CONFIG_BETA* ]]
  [[ "$body" == *"$RUN_URL"* ]]
  [[ "$body" == *prepare* ]]
}

@test "CI-T384 the next release of a blocked series opens no other issue, another series does" {
  local lost
  lost=$(lost_file 'CONFIG_ALPHA gone')
  stopped 7.4.1 maintained prepare "$lost"
  stopped 7.4.2 maintained prepare "$lost"
  [[ "$(issue_count)" -eq 1 ]]
  stopped 7.5.1 maintained prepare "$lost"
  [[ "$(titles | sort)" == $'linux series 7.4 update stopped\nlinux series 7.5 update stopped' ]]
}

# blocked_file LINE...: a lost-options file with these lines, as
# prepare-kernel-update.sh writes blocked.txt: the refused version, then the
# lost options.
blocked_file() {
  printf '%s\n' "$@" >"$TEST_ROOT/blocked.txt"
  echo "$TEST_ROOT/blocked.txt"
}

@test "CI-T384 the lost-options file may start with the version of the refused series" {
  stopped 7.4.1 maintained prepare \
    "$(blocked_file 7.4.1 'lost CONFIG_ALPHA gone' 'lost CONFIG_BETA off')"
  [[ "$(titles)" == "linux series 7.4 update stopped" ]]
  local body
  body=$(body_of "linux series 7.4 update stopped")
  echo "body: $body"
  [[ "$body" == *CONFIG_ALPHA* ]]
  [[ "$body" == *CONFIG_BETA* ]]
}

# refused_blocked_file LINE...: reporting 7.4.1 with such a file is exit 1.
refused_blocked_file() {
  echo "file: $*"
  report stopped 7.4.1 prepare "$RUN_URL" maintained "$(blocked_file "$@")"
  [[ "$status" -eq 1 ]]
  [[ -z "$output" ]]
  [[ -n "$stderr" ]]
  [[ "$(issue_count)" -eq 0 ]]
}

@test "CI-T384 a lost-options file of another version, or without options, is refused" {
  local lost='lost CONFIG_ALPHA gone' first
  for first in 7.4.2 7.5.1 7.4 7.4.10 '7.4.1 extra' 7x4x1; do
    refused_blocked_file "$first" "$lost"
  done
  refused_blocked_file "$lost" 7.4.1
  refused_blocked_file 7.4.1 "$lost" 7.4.1
  refused_blocked_file "$lost" 7.4.1 "$lost"
  refused_blocked_file 7.4.1 7.4.1 "$lost"
  refused_blocked_file 7.4.1
  [[ "$(gh_writes)" -eq 0 ]]
}

@test "CI-T385 the issue says that the packaged series is end of life" {
  stopped 7.4.1 ended
  local body
  body=$(body_of "linux 7.4.1 update stopped (packaged series ended)")
  echo "body: $body"
  [[ "${body,,}" == *"end of life"* ]]
  [[ "${body,,}" != *"not listed"* ]]
}

@test "CI-T385 the issue says that the packaged series is not listed" {
  stopped 7.4.1 unlisted
  local body
  body=$(body_of "linux 7.4.1 update stopped (packaged series not listed)")
  echo "body: $body"
  [[ "${body,,}" == *"not listed"* ]]
}

@test "CI-T385 the issue of a blocked series says it too, and a maintained series is not called ended" {
  stopped 7.4.1 ended prepare "$(lost_file 'CONFIG_ALPHA gone')"
  local body
  body=$(body_of "linux series 7.4 update stopped (packaged series ended)")
  [[ "${body,,}" == *"end of life"* ]]

  stopped 7.3.12 maintained
  body=$(body_of "linux 7.3.12 update stopped")
  echo "body: $body"
  [[ -n "$body" ]]
  [[ "${body,,}" != *"end of life"* ]]
  [[ "${body,,}" != *"not listed"* ]]
}

@test "CI-T383 an open issue whose title only resembles the one to open does not suppress it" {
  add_issue open 1 "linux 7.3.12 update stopped again"
  add_issue open 2 "re: linux 7.3.12 update stopped"
  add_issue open 3 "linux 7.3.120 update stopped"
  add_issue open 4 "linux 7x3x12 update stopped"
  add_issue open 5 "linux series 7.4 update stopped (old)"
  stopped 7.3.12
  [[ "$(issue_count)" -eq 6 ]]
  stopped 7.4.1 maintained prepare "$(lost_file 'CONFIG_ALPHA gone')"
  [[ "$(issue_count)" -eq 7 ]]
}

# escalates ARGS...: the report of one failure, maintained first: a change of the
# packaged series' state opens one more issue, once for each state.
escalates() { # TITLE VERSION [STEP [LOST_FILE]]
  local title=$1 version=$2 step=${3:-build} lost=${4:-} state
  : >"$GH_STUB_ISSUES"
  for state in maintained ended ended unlisted unlisted maintained ended; do
    stopped "$version" "$state" "$step" "$lost"
  done
  [[ "$(titles)" == "$title"$'\n'"$title (packaged series ended)"$'\n'"$title (packaged series not listed)" ]]
  [[ "$(numbers open)" == "1 2 3" ]]
}

@test "CI-T385 a series that ends or leaves the list is told although an earlier issue is open" {
  escalates "linux 7.3.12 update stopped" 7.3.12
  escalates "linux series 7.4 update stopped" 7.4.1 prepare "$(lost_file 'CONFIG_ALPHA gone')"
}

@test "CI-T385 the title of a failed check never has a suffix" {
  stopped - maintained plan
  stopped - ended plan
  stopped - unlisted plan
  [[ "$(titles)" == "linux update check failed" ]]
}

# ---------------------------------------------------------------- resolved

@test "CI-T386 taking a version closes the issues for it and for older ones, not for newer ones" {
  add_issue open 1 "linux 7.3.9 update stopped"
  add_issue open 2 "linux 7.3.10 update stopped"
  add_issue open 3 "linux 7.3.11 update stopped"
  add_issue open 4 "linux 7.4.1 update stopped"
  add_issue open 5 "linux series 7.4 update stopped"
  add_issue open 6 "some other issue"
  resolved 7.3.10
  [[ "$(numbers closed)" == "1 2" ]]
  [[ "$(numbers open)" == "3 4 5 6" ]]
}

@test "CI-T386 taking 7.3.12 leaves the issues of 7.4 open" {
  add_issue open 1 "linux series 7.4 update stopped"
  add_issue open 2 "linux 7.4.1 update stopped"
  add_issue open 3 "linux 7.3.12 update stopped"
  resolved 7.3.12
  [[ "$(numbers open)" == "1 2" ]]
  [[ "$(numbers closed)" == 3 ]]
}

@test "CI-T386 taking a release of a new series closes the issue of that series and of older ones" {
  add_issue open 1 "linux series 7.4 update stopped"
  add_issue open 2 "linux series 7.5 update stopped"
  add_issue open 3 "linux 7.3.20 update stopped"
  add_issue open 4 "linux series 7.6 update stopped"
  resolved 7.5.1
  [[ "$(numbers closed)" == "1 2 3" ]]
  [[ "$(numbers open)" == 4 ]]
}

@test "CI-T386 versions are compared as numbers, not as text" {
  add_issue open 1 "linux 7.9.5 update stopped"
  add_issue open 2 "linux series 7.9 update stopped"
  add_issue open 3 "linux 7.10.10 update stopped"
  add_issue open 4 "linux series 7.11 update stopped"
  resolved 7.10.9
  [[ "$(numbers closed)" == "1 2" ]]
  [[ "$(numbers open)" == "3 4" ]]
  resolved 7.10.10
  [[ "$(numbers closed)" == "1 2 3" ]]
}

@test "CI-T386 a version without a point number closes the issue of its series only up to it" {
  add_issue open 1 "linux 7.4 update stopped"
  add_issue open 2 "linux series 7.4 update stopped"
  add_issue open 3 "linux 7.4.1 update stopped"
  resolved 7.4
  [[ "$(numbers closed)" == "1 2" ]]
  [[ "$(numbers open)" == 3 ]]
}

@test "CI-T386 with nothing to close, resolved succeeds and changes nothing" {
  add_issue closed 1 "linux 7.3.9 update stopped"
  add_issue open 2 "some other issue"
  resolved 7.3.12
  [[ "$(numbers open)" == 2 ]]
  [[ "$(issue_count)" -eq 2 ]]
}

@test "CI-T386 issues with a suffix are closed by the same version rules" {
  add_issue open 1 "linux 7.3.11 update stopped (packaged series ended)"
  add_issue open 2 "linux 7.3.12 update stopped (packaged series not listed)"
  add_issue open 3 "linux series 7.3 update stopped (packaged series ended)"
  add_issue open 4 "linux 7.3.13 update stopped (packaged series ended)"
  add_issue open 5 "linux series 7.4 update stopped (packaged series not listed)"
  add_issue open 6 "linux 7.3.11 update stopped (something else)"
  resolved 7.3.12
  [[ "$(numbers closed)" == "1 2 3" ]]
  [[ "$(numbers open)" == "4 5 6" ]]
}

# ---------------------------------------------------------------- authors

@test "CI-T387 an issue with the same title by somebody else does not suppress the report" {
  add_issue open 1 "linux 7.3.12 update stopped" mallory
  add_issue open 2 "linux series 7.4 update stopped" mallory
  add_issue open 3 "linux update check failed" app/dependabot
  add_issue open 4 "linux 7.3.13 update stopped" github-actions
  stopped 7.3.12
  stopped 7.4.1 maintained prepare "$(lost_file 'CONFIG_ALPHA gone')"
  stopped -
  stopped 7.3.13
  [[ "$(issue_count)" -eq 8 ]]
}

@test "CI-T387 an issue by somebody else is never closed" {
  add_issue open 1 "linux 7.3.12 update stopped" mallory
  add_issue open 2 "linux series 7.3 update stopped" mallory
  add_issue open 3 "linux update check failed" app/dependabot
  # control: the workflow's own issue with the same title is closed
  add_issue open 4 "linux 7.3.12 update stopped"
  resolved 7.3.12
  [[ "$(numbers closed)" == 4 ]]
  [[ "$(numbers open)" == "1 2 3" ]]
}

@test "CI-T387 the failed versions do not include issues opened by somebody else" {
  add_issue open 1 "linux 7.4.1 update stopped" mallory
  add_issue open 2 "linux 7.4.2 update stopped" app/dependabot
  add_issue open 3 "linux 7.3.12 update stopped"
  report failed
  [[ "$status" -eq 0 ]]
  [[ "$output" == 7.3.12 ]]
}

# ---------------------------------------------------------------- gh failures

# failed_report: the run failed and said why.
failed_report() {
  [[ "$status" -eq 1 ]]
  [[ -z "$output" ]]
  [[ -n "$stderr" ]]
}

@test "CI-T388 a list that fails is a failure, and nothing is written" {
  add_issue open 1 "linux 7.3.12 update stopped"
  export GH_STUB_FAIL=list
  report stopped 7.3.13 build "$RUN_URL" maintained
  failed_report
  report resolved 7.3.12
  failed_report
  report failed
  failed_report
  [[ "$(gh_writes)" -eq 0 ]]
}

@test "CI-T388 a report whose issue cannot be created is a failure" {
  export GH_STUB_FAIL=create
  report stopped 7.3.12 build "$RUN_URL" maintained
  failed_report
  report stopped 7.4.1 prepare "$RUN_URL" maintained "$(lost_file 'CONFIG_ALPHA gone')"
  failed_report
  report stopped - plan "$RUN_URL" maintained
  failed_report
  [[ "$(issue_count)" -eq 0 ]]
}

@test "CI-T388 an issue that cannot be closed is a failure, even when others can" {
  add_issue open 1 "linux 7.3.9 update stopped"
  add_issue open 2 "linux 7.3.10 update stopped"
  add_issue open 3 "linux 7.3.11 update stopped"
  export GH_STUB_FAIL_CLOSE=1
  report resolved 7.3.11
  failed_report
  [[ "$(state_of 1)" == open ]]

  : >"$GH_STUB_ISSUES"
  add_issue open 1 "linux 7.3.9 update stopped"
  add_issue open 2 "linux 7.3.10 update stopped"
  add_issue open 3 "linux 7.3.11 update stopped"
  export GH_STUB_FAIL_CLOSE=3
  report resolved 7.3.11
  failed_report
  [[ "$(state_of 3)" == open ]]

  unset GH_STUB_FAIL_CLOSE
  export GH_STUB_FAIL=close
  report resolved 7.3.11
  failed_report
}

# ---------------------------------------------------------------- no version,
# long lists, the failed versions, arguments

@test "CI-T389 a failure without a version opens one issue, closed by the next resolved" {
  stopped - maintained plan
  stopped - maintained plan
  [[ "$(issue_count)" -eq 1 ]]
  [[ "$(titles)" == "linux update check failed" ]]
  local body
  body=$(body_of "linux update check failed")
  echo "body: $body"
  [[ "$body" == *plan* ]]
  [[ "$body" == *"$RUN_URL"* ]]
  resolved 7.3.11
  [[ "$(numbers closed)" == 1 ]]
}

# fill_issues: 40 open issues of the workflow's account that are about something
# else, so that what follows is beyond gh's default list of 30.
fill_issues() {
  local n
  for n in $(seq 1 40); do
    add_issue open "$n" "filler $n"
  done
}

@test "CI-T389 an existing issue beyond the first 30 still suppresses the report" {
  fill_issues
  add_issue open 41 "linux 7.3.12 update stopped"
  stopped 7.3.12
  [[ "$(issue_count)" -eq 41 ]]
}

@test "CI-T389 a very long issue list still finds the matching issue, every time" {
  # Far more than a pipe holds, the match first: a reader that stops at the
  # match must not fail the writer and so open a duplicate.
  add_issue open 1 "linux 7.3.12 update stopped"
  awk -v bot="$BOT" 'BEGIN { pad = sprintf("%100s", ""); gsub(/ /, "x", pad)
    for (n = 2; n <= 3001; n++) printf "open\t%d\tfiller %d %s\t%s\t\n", n, n, pad, bot }' \
    >>"$GH_STUB_ISSUES"
  (($(wc -c <"$GH_STUB_ISSUES") > 200000))
  for _ in 1 2 3 4 5; do
    stopped 7.3.12 >/dev/null
  done
  [[ "$(issue_count)" -eq 3001 ]]
}

@test "CI-T389 an issue beyond the first 30 is closed and listed as failed" {
  fill_issues
  add_issue open 41 "linux 7.3.12 update stopped"
  report failed
  [[ "$status" -eq 0 ]]
  [[ "$output" == 7.3.12 ]]
  resolved 7.3.12
  [[ "$(numbers closed)" == 41 ]]
}

@test "CI-T389 failed prints the versions with an open issue of the workflow, one per line" {
  add_issue open 1 "linux 7.4.1 update stopped"
  add_issue closed 2 "linux 7.3.9 update stopped"
  add_issue open 3 "linux series 7.5 update stopped"
  add_issue open 4 "linux update check failed"
  add_issue open 5 "linux 7.3.12 update stopped"
  add_issue open 6 "linux 7.6 update stopped"
  # titles that hold no valid version
  add_issue open 7 "linux 07.4.1 update stopped"
  add_issue open 8 "linux 7.4.1; x update stopped"
  add_issue open 9 "linux 7.4.1 update stopped again"
  add_issue open 10 "not linux 7.7.1 update stopped"
  report failed
  [[ "$status" -eq 0 ]]
  [[ "$(sort <<<"$output")" == $'7.3.12\n7.4.1\n7.6' ]]
  [[ "$(gh_writes)" -eq 0 ]]
}

@test "CI-T389 failed prints the versions of issues with a suffix too" {
  add_issue open 1 "linux 7.3.12 update stopped (packaged series ended)"
  add_issue open 2 "linux 7.4.1 update stopped (packaged series not listed)"
  add_issue open 3 "linux series 7.5 update stopped (packaged series ended)"
  add_issue open 4 "linux 7.4.2 update stopped (something else)"
  add_issue closed 5 "linux 7.4.3 update stopped (packaged series ended)"
  report failed
  [[ "$status" -eq 0 ]]
  [[ "$(sort <<<"$output")" == $'7.3.12\n7.4.1' ]]
}

@test "CI-T389 failed prints nothing when no version failed" {
  add_issue closed 1 "linux 7.4.1 update stopped"
  add_issue open 2 "linux update check failed"
  report failed
  [[ "$status" -eq 0 ]]
  [[ -z "$output" ]]
}

@test "CI-T389 a version that was reported is listed as failed until it is resolved" {
  stopped 7.4.1
  report failed
  [[ "$status" -eq 0 ]]
  [[ "$output" == 7.4.1 ]]
  resolved 7.4.1
  report failed
  [[ "$status" -eq 0 ]]
  [[ -z "$output" ]]
}

@test "CI-T389 a wrong command or number of arguments is a usage error" {
  local lost
  lost=$(lost_file 'CONFIG_ALPHA gone')
  report
  [[ "$status" -eq 2 ]]
  report bogus
  [[ "$status" -eq 2 ]]
  report stopped
  [[ "$status" -eq 2 ]]
  report stopped 7.3.12 build "$RUN_URL"
  [[ "$status" -eq 2 ]]
  report stopped 7.3.12 build "$RUN_URL" maintained "$lost" extra
  [[ "$status" -eq 2 ]]
  report resolved
  [[ "$status" -eq 2 ]]
  report resolved 7.3.12 extra
  [[ "$status" -eq 2 ]]
  report failed extra
  [[ "$status" -eq 2 ]]
  [[ "$(gh_writes)" -eq 0 ]]
}

# refused ARGS...
refused() {
  report "$@"
  [[ "$status" -eq 1 || "$status" -eq 2 ]]
  [[ -z "$output" ]]
  [[ -n "$stderr" ]]
}

@test "CI-T389 a malformed version, status or lost-options file is refused and nothing is written" {
  add_issue open 1 "linux 7.3.9 update stopped"
  local v
  # the single quotes keep the hostile values literal
  # shellcheck disable=SC2016
  for v in '' 7 07.4.1 7.4.0 7.4.1.2 '7.4.1; touch pwned' '$(touch pwned)' ../7.4.1 \
    $'7.4.1\n' 7.4.1-rc1 12345.1 v7.4.1; do
    refused stopped "$v" build "$RUN_URL" maintained
    refused resolved "$v"
  done
  refused resolved -
  refused stopped 7.3.12 build "$RUN_URL" bogus
  refused stopped 7.3.12 build "$RUN_URL" ''
  refused stopped 7.4.1 prepare "$RUN_URL" maintained "$TEST_ROOT/no-such-file"
  [[ "$(gh_writes)" -eq 0 ]]
  [[ ! -e "$TEST_ROOT/pwned" ]]
}
