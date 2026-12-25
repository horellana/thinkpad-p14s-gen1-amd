#!/usr/bin/env bats
# scripts/pick-kernel-update.sh (which release an automatic update should try)
# against release lists served over file://, a copy of the repository with a
# chosen %linux-version and skip list, and the logging curl wrapper from the
# update-linux fixtures. Offline.
#
# Interface under test: no arguments; KERNEL_UPDATE_RELEASES_URL,
# KERNEL_UPDATE_SKIP_FILE (default ci/skipped-kernel-versions.txt of the
# script's repository), KERNEL_UPDATE_FAILED_VERSIONS; stdout lines
# "packaged V", "status maintained|ended|unlisted" and 0 to 2
# "candidate series|point V" in the order to try; exit 0, or 1 on failure.
#
# Lists built by releases() name latest_stable 9.9.9, which no list contains:
# a script that reads it cannot pass.

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  common_setup
  REAL_CURL=$(command -v curl)
  export REAL_CURL
  export STUB_LOG="$TEST_ROOT/stub.log"
  : >"$STUB_LOG"
  export PATH="$REPO_ROOT/tests/fixtures/update-linux/bin:$PATH"
  unset CURL_STUB_TIMEOUT_MATCH KERNEL_UPDATE_SKIP_FILE \
    KERNEL_UPDATE_FAILED_VERSIONS KERNEL_UPDATE_RELEASES_URL
  FX="$REPO_ROOT/tests/fixtures/kernel-update/releases"
  PREPO="$TEST_ROOT/repo"
  SCM_REL=channel/thinkpad-p14s-gen1-amd/packages/linux.scm
  SKIP="$PREPO/ci/skipped-kernel-versions.txt"
  LIST="$TEST_ROOT/releases.json"
  mkdir -p "$TEST_ROOT/cwd"
  make_repo 7.3.11
}

teardown() {
  common_teardown
}

# make_repo VERSION: the scripts, linux.scm with %linux-version set to VERSION
# and a skip list that skips nothing.
make_repo() {
  rm -rf "${PREPO:?}"
  copy_repo_tree "$PREPO" scripts "$SCM_REL"
  set_packaged "$1"
  mkdir -p "$PREPO/ci"
  printf '# skipped releases\n' >"$SKIP"
}

set_packaged() {
  sed -i "s/^(define %linux-version \".*\")\$/(define %linux-version \"$1\")/" "$PREPO/$SCM_REL"
}

# releases MONIKER:VERSION[:eol]...: a releases.json in kernel.org's shape.
releases() {
  jq -n '{latest_stable: {version: "9.9.9"},
          releases: [$ARGS.positional[] | split(":")
                     | {moniker: .[0], version: .[1], iseol: (.[2] == "eol"),
                        released: {isodate: "2026-12-20"}}]}' \
    --args "$@" >"$LIST"
}

# skip_list LINE...: replace the skip list.
skip_list() { printf '%s\n' "$@" >"$SKIP"; }

# pick [URL]: run the script from an unrelated directory. Sets $status, $output
# and $stderr. Fails first if the script is missing, so that "must fail" cases
# cannot pass for that reason.
pick() {
  [[ -f "$PREPO/scripts/pick-kernel-update.sh" ]] || {
    echo "scripts/pick-kernel-update.sh does not exist" >&2
    return 1
  }
  export KERNEL_UPDATE_RELEASES_URL="${1:-file://$LIST}"
  cd "$TEST_ROOT/cwd" || return 1
  run --separate-stderr bash "$PREPO/scripts/pick-kernel-update.sh"
}

# expect PACKAGED STATUS [series|point VERSION]...: exit 0 and exactly these
# lines on stdout.
expect() {
  local want="packaged $1"$'\n'"status $2"
  shift 2
  while (($# > 0)); do
    want+=$'\n'"candidate $1 $2"
    shift 2
  done
  if [[ "$status" -ne 0 || "$output" != "$want" ]]; then
    printf 'status %s\n--- want\n%s\n--- got\n%s\n--- stderr\n%s\n' \
      "$status" "$want" "$output" "$stderr" >&2
    return 1
  fi
}

# assert_refused: exit 1, a message, nothing on stdout.
assert_refused() {
  if [[ "$status" -ne 1 || -n "$output" || -z "$stderr" ]]; then
    printf 'status %s\n--- stdout\n%s\n--- stderr\n%s\n' "$status" "$output" "$stderr" >&2
    return 1
  fi
}

# ---------------------------------------------------------------- point release

@test "CI-T330 a newer release of the packaged series is the one candidate" {
  releases stable:7.3.12 longterm:6.12.60
  pick
  expect 7.3.11 maintained point 7.3.12
}

@test "CI-T330 the first point release of a packaged x.y is taken" {
  make_repo 7.4
  releases stable:7.4.1
  pick
  expect 7.4 maintained point 7.4.1
}

@test "CI-T331 the packaged version being the newest gives no candidate" {
  releases stable:7.3.11 longterm:6.12.60
  pick
  expect 7.3.11 maintained
}

@test "CI-T331 an older release of the packaged series is never a candidate" {
  releases stable:7.3.10
  pick
  expect 7.3.11 maintained
}

@test "CI-T332 kernel.org's list of 2026-12-25 gives nothing to do although latest_stable is 7.4" {
  # guard: the recorded file still is the trap it was recorded for
  [[ "$(jq -r .latest_stable.version "$FX/live-2026-12-25.json")" == 7.4 ]]
  pick "file://$FX/live-2026-12-25.json"
  expect 7.3.11 maintained
}

@test "CI-T332 kernel.org's list of 2026-12-25 offers 7.3.11, not 7.4, to a package on 7.3.10" {
  make_repo 7.3.10
  pick "file://$FX/live-2026-12-25.json"
  expect 7.3.10 maintained point 7.3.11
}

# ---------------------------------------------------------------- series and point

@test "CI-T333 a new series with a point release is tried before the pending point release" {
  releases stable:7.3.12 stable:7.4.1
  pick
  expect 7.3.11 maintained series 7.4.1 point 7.3.12
  releases stable:7.4.1 stable:7.3.12
  pick
  expect 7.3.11 maintained series 7.4.1 point 7.3.12
}

@test "CI-T333 a series that failed before gives way to the pending point release" {
  releases stable:7.4.1 stable:7.3.12
  export KERNEL_UPDATE_FAILED_VERSIONS="7.4.1"
  pick
  expect 7.3.11 maintained point 7.3.12
  export KERNEL_UPDATE_FAILED_VERSIONS=$'  7.2.9\n7.4.1\t7.3.5 \n'
  pick
  expect 7.3.11 maintained point 7.3.12
}

@test "CI-T333 a series that failed before is tried again when no point release is pending" {
  releases stable:7.4.1 stable:7.3.11
  export KERNEL_UPDATE_FAILED_VERSIONS="7.4.1"
  pick
  expect 7.3.11 maintained series 7.4.1
}

@test "CI-T333 other failed versions, or none, leave both candidates" {
  releases stable:7.4.10 stable:7.3.12
  local failed
  for failed in '' '   ' '7.4.1' '7.3.12' '4.10'; do
    echo "failed: '$failed'" >&2
    export KERNEL_UPDATE_FAILED_VERSIONS="$failed"
    pick
    expect 7.3.11 maintained series 7.4.10 point 7.3.12
  done
}

@test "CI-T333 a malformed failed version is refused" {
  releases stable:7.4.1 stable:7.3.12
  local bad
  for bad in 'v7.4.1' '7.4.1,7.3.12' '7.4.1 latest' '07.4.1' '7.4.0' '*'; do
    echo "failed: '$bad'" >&2
    export KERNEL_UPDATE_FAILED_VERSIONS="$bad"
    pick
    assert_refused
  done
}

# ---------------------------------------------------------------- ended or unlisted

@test "CI-T334 an ended packaged series moves to 7.4, listed as stable or as mainline" {
  local moniker
  for moniker in stable mainline; do
    echo "moniker: $moniker" >&2
    releases "$moniker:7.4" stable:7.3.11:eol
    pick
    expect 7.3.11 ended series 7.4
  done
}

@test "CI-T334 an unlisted packaged series moves to 7.4, listed as stable or as mainline" {
  local moniker
  for moniker in stable mainline; do
    echo "moniker: $moniker" >&2
    releases "$moniker:7.4" longterm:6.12.60
    pick
    expect 7.3.11 unlisted series 7.4
  done
}

@test "CI-T334 the last release of an ended series is still offered after the new series" {
  releases stable:7.4 stable:7.3.12:eol
  pick
  expect 7.3.11 ended series 7.4 point 7.3.12
}

@test "CI-T335 an ended series with only a release candidate ahead has no candidate" {
  releases mainline:7.5-rc1 stable:7.4.3:eol
  make_repo 7.4.3
  pick
  expect 7.4.3 ended
}

@test "CI-T336 release candidates, linux-next and older series are never candidates" {
  releases mainline:7.5-rc1 linux-next:next-20261224 linux-next:7.9.1 \
    snapshot:7.8.1 stable:7.3.11:eol stable:7.2.30 longterm:6.18.71 longterm:6.12.123
  pick
  expect 7.3.11 ended
}

@test "CI-T336 a release candidate of a newer series does not join a pending point release" {
  releases mainline:7.4-rc7 stable:7.3.12
  pick
  expect 7.3.11 maintained point 7.3.12
}

# ---------------------------------------------------------------- order

@test "CI-T337 7.3.10 is newer than 7.3.9" {
  make_repo 7.3.9
  releases stable:7.3.10
  pick
  expect 7.3.9 maintained point 7.3.10
  make_repo 7.3.10
  releases stable:7.3.9
  pick
  expect 7.3.10 maintained
}

@test "CI-T337 series 7.10 is newer than 7.9" {
  make_repo 7.9.3
  releases stable:7.10.1
  pick
  expect 7.9.3 unlisted series 7.10.1
  make_repo 7.10.1
  releases stable:7.9.3
  pick
  expect 7.10.1 unlisted
}

@test "CI-T337 of several newer series 8.0.1 is newer than 7.20.3" {
  releases stable:8.0.1 stable:7.20.3 stable:7.3.11
  pick
  expect 7.3.11 maintained series 8.0.1
  releases stable:7.3.11 stable:7.20.3 stable:8.0.1
  pick
  expect 7.3.11 maintained series 8.0.1
}

@test "CI-T337 the newest of several listed candidates is chosen numerically" {
  make_repo 7.3.1
  releases stable:7.3.12 stable:7.3.9 stable:7.9.1 stable:7.10.1
  pick
  expect 7.3.1 maintained series 7.10.1 point 7.3.12
  releases stable:7.10.1 stable:7.9.1 stable:7.3.9 stable:7.3.12
  pick
  expect 7.3.1 maintained series 7.10.1 point 7.3.12
}

# ---------------------------------------------------------------- longterm and several series

@test "CI-T338 a packaged series listed as longterm is still followed" {
  releases longterm:7.3.12
  pick
  expect 7.3.11 maintained point 7.3.12
}

@test "CI-T338 a newer series listed as longterm is taken" {
  releases longterm:7.4.5 longterm:7.3.11
  pick
  expect 7.3.11 maintained series 7.4.5
}

@test "CI-T338 7.5.1 is taken from a longterm 7.4" {
  make_repo 7.4.9
  releases stable:7.5.1 longterm:7.4.9
  pick
  expect 7.4.9 maintained series 7.5.1
}

@test "CI-T339 the newest series with a point release wins over a newer x.y without one" {
  releases mainline:7.6 stable:7.5.2 stable:7.4.7 stable:7.3.11
  pick
  expect 7.3.11 maintained series 7.5.2
  releases mainline:7.6 stable:7.5.2 stable:7.3.11:eol
  pick
  expect 7.3.11 ended series 7.5.2
}

@test "CI-T339 a newer series that has ended is not chosen" {
  releases stable:7.5.9:eol stable:7.4.7 stable:7.3.11
  pick
  expect 7.3.11 maintained series 7.4.7
  releases stable:7.5.9:eol stable:7.3.11
  pick
  expect 7.3.11 maintained
}

@test "CI-T339 an x.y without a point release is taken only when no other newer series exists" {
  releases mainline:7.4 stable:7.3.11
  pick
  expect 7.3.11 maintained
  releases mainline:7.4 stable:7.3.11:eol
  pick
  expect 7.3.11 ended series 7.4
  releases mainline:7.5 stable:7.4.1:eol stable:7.3.11:eol
  pick
  expect 7.3.11 ended series 7.5
}

# ---------------------------------------------------------------- skip list

@test "CI-T340 a skipped point release is not offered and a later one is" {
  releases stable:7.3.12
  skip_list 7.3.12
  pick
  expect 7.3.11 maintained
  releases stable:7.3.13
  pick
  expect 7.3.11 maintained point 7.3.13
}

@test "CI-T340 a skipped series release gives the next eligible series or the point release" {
  releases stable:7.5.1 stable:7.4.3 stable:7.3.12
  skip_list 7.5.1
  pick
  expect 7.3.11 maintained series 7.4.3 point 7.3.12
  skip_list 7.5.1 7.4.3
  pick
  expect 7.3.11 maintained point 7.3.12
}

@test "CI-T340 a skipped x.y is not taken even when the packaged series has ended" {
  releases mainline:7.4 stable:7.3.11:eol
  skip_list 7.4
  pick
  expect 7.3.11 ended
}

@test "CI-T340 a skipped version matches whole versions only" {
  releases stable:7.4.10 stable:7.3.12
  skip_list 7.3.1 7.4.1 3.12 7.4
  pick
  expect 7.3.11 maintained series 7.4.10 point 7.3.12
}

@test "CI-T340 comments and blank lines are allowed in the skip list" {
  releases stable:7.4.1 stable:7.3.12
  skip_list '# reverted releases' '' '7.3.12  # boot hang' '# 7.4.1'
  pick
  expect 7.3.11 maintained series 7.4.1
}

@test "CI-T340 the last line of the skip list counts without a final newline" {
  releases stable:7.3.12
  printf '# reverted\n7.3.12' >"$SKIP"
  pick
  expect 7.3.11 maintained
}

@test "CI-T340 stray blanks or CRLF never silently undo a skip" {
  releases stable:7.3.12
  local line
  for line in ' 7.3.12' '7.3.12 ' $'7.3.12\t' $'7.3.12\r'; do
    printf 'line: %q\n' "$line" >&2
    printf '%s\n' "$line" >"$SKIP"
    pick
    # either honored or refused; never offered
    if [[ "$status" -eq 0 ]]; then
      expect 7.3.11 maintained
    else
      assert_refused
    fi
  done
}

@test "CI-T340 a malformed skip line is an error" {
  releases stable:7.3.12
  local line
  for line in 'v7.3.12' '7.3.x' '7.3.12-' '7.3.012' '7.3.0' '7,3,12' '7.3.12 7.3.13' \
    '7.3.*' 'linux 7.3.12' '- 7.3.12'; do
    echo "line: '$line'" >&2
    skip_list '# reverted' "$line"
    pick
    assert_refused
  done
}

@test "CI-T340 a missing or unreadable skip list is an error" {
  releases stable:7.3.12
  rm -f "${SKIP:?}"
  pick
  assert_refused
  mkdir "$SKIP"
  pick
  assert_refused
  if [[ "$(id -u)" -ne 0 ]]; then
    rmdir "${SKIP:?}"
    skip_list 7.3.12
    chmod 000 "$SKIP"
    pick
    assert_refused
  fi
}

@test "CI-T340 KERNEL_UPDATE_SKIP_FILE replaces the repository's list" {
  releases stable:7.3.12
  printf '7.3.12\n' >"$TEST_ROOT/other-skips"
  export KERNEL_UPDATE_SKIP_FILE="$TEST_ROOT/other-skips"
  pick
  expect 7.3.11 maintained
  export KERNEL_UPDATE_SKIP_FILE="$TEST_ROOT/no-such-file"
  pick
  assert_refused
}

@test "CI-T340 the repository ships a skip list that the script accepts" {
  releases stable:7.3.11
  [[ -f "$REPO_ROOT/ci/skipped-kernel-versions.txt" ]]
  cp "$REPO_ROOT/ci/skipped-kernel-versions.txt" "$SKIP"
  pick
  expect 7.3.11 maintained
}

# ---------------------------------------------------------------- unusable answers

# refuses TEXT: TEXT served as releases.json is an error.
refuses() {
  echo "releases.json: ${1:0:200}" >&2
  printf '%s' "$1" >"$LIST"
  pick
  assert_refused
}

@test "CI-T341 an answer that is not a release list is refused" {
  releases stable:7.3.12
  local good
  good=$(cat "$LIST")
  refuses '<html><body>502 Bad Gateway 7.3.12</body></html>'
  refuses ''
  refuses "${good:0:$((${#good} - 20))}"
  refuses '{}'
  refuses '{"latest_stable": {"version": "7.3.12"}}'
  refuses 'null'
  refuses '"7.3.12"'
  refuses '[{"moniker": "stable", "version": "7.3.12", "iseol": false}]'
}

@test "CI-T341 a releases value of the wrong type is refused" {
  refuses '{"releases": null}'
  refuses '{"releases": "7.3.12"}'
  refuses '{"releases": 7}'
  refuses '{"releases": {"a": {"moniker": "stable", "version": "7.3.12", "iseol": false}}}'
  refuses '{"releases": [1, "7.3.12", null, []]}'
}

@test "CI-T341 a list with nothing usable is refused" {
  refuses '{"releases": []}'
  releases mainline:7.5-rc1 linux-next:next-20261224
  pick
  assert_refused
  releases stable:x.y longterm:latest
  pick
  assert_refused
}

# ---------------------------------------------------------------- hostile versions

# with_entry JSON_VALUE: valid 7.3.12 beside one stable entry with that version.
with_entry() {
  jq -n --argjson v "$1" \
    '{latest_stable: {version: $v},
      releases: [{moniker: "stable", version: $v, iseol: false},
                 {moniker: "stable", version: "7.3.12", iseol: false}]}' >"$LIST"
}

assert_nothing_executed() {
  local found
  found=$(find "${TEST_ROOT:?}" -name '*pwned*')
  [[ -z "$found" ]]
}

@test "CI-T342 a version with shell, path or newline tricks is never printed or run" {
  local bad
  for bad in '7.4.1; touch pwned' '$(touch pwned)' '7.4.1$(touch pwned)' '`touch pwned`' \
    'a[$(touch pwned)]' '7.4.1 | touch pwned' '../7.4.1' '7.4.1/../../pwned' '-n' \
    $'7.4.1\n' $'7.4.1\ncandidate point 9.9.9' $'\n7.4.1' $'7.4.1\r' '7.4.1 ' ' 7.4.1' \
    '7.4.1&x=1' '7.4.1#' 'v7.4.1' '*'; do
    printf 'version: %q\n' "$bad" >&2
    with_entry "$(jq -n --arg v "$bad" '$v')"
    pick
    expect 7.3.11 maintained point 7.3.12
    assert_nothing_executed
  done
}

@test "CI-T342 a version that is not x.y or x.y.z with small numbers is ignored" {
  local bad
  for bad in '07.4.1' '7.04.1' '7.4.01' '0.4.1' '7.4.0' '7.4.1.1' '7' '7.' '7..1' '7.4.1-rc1' \
    '99999999999999999999.1.1' '7.99999999999999999999.1' '7.4.99999999999999999999' \
    '10000.1.1' '7.10000.1' '7.4.10000'; do
    echo "version: '$bad'" >&2
    with_entry "\"$bad\""
    pick
    expect 7.3.11 maintained point 7.3.12
  done
}

@test "CI-T342 a version that is not a string is ignored" {
  local bad
  for bad in '7.5' '8' 'null' 'true' '["7.4.1"]' '{"version": "7.4.1"}'; do
    echo "version: $bad" >&2
    with_entry "$bad"
    pick
    expect 7.3.11 maintained point 7.3.12
    assert_nothing_executed
  done
}

# ---------------------------------------------------------------- fetching

@test "CI-T343 an unreachable list fails naming the URL" {
  local url="file://$TEST_ROOT/does-not-exist/releases.json"
  pick "$url"
  assert_refused
  [[ "$stderr" == *"$url"* ]]
}

@test "CI-T343 a timed out request fails naming the URL" {
  releases stable:7.3.12
  export CURL_STUB_TIMEOUT_MATCH=releases.json
  pick
  assert_refused
  [[ "$stderr" == *"file://$LIST"* ]]
  command grep -q '^curl ' "$STUB_LOG"
}

@test "CI-T343 kernel.org's releases.json is the default list" {
  releases stable:7.3.12
  # the wrapper answers "timed out" without any network access
  export CURL_STUB_TIMEOUT_MATCH=https://
  [[ -f "$PREPO/scripts/pick-kernel-update.sh" ]]
  run --separate-stderr bash "$PREPO/scripts/pick-kernel-update.sh"
  assert_refused
  [[ "$stderr" == *https://www.kernel.org/releases.json* ]]
}

@test "CI-T343 the request has a total timeout, a connect timeout and a size limit" {
  releases stable:7.3.12
  pick
  expect 7.3.11 maintained point 7.3.12
  [[ "$(command grep -c '^curl ' "$STUB_LOG")" -ge 1 ]]
  local line
  while IFS= read -r line; do
    echo "$line" >&2
    [[ "$line " =~ \ (--max-time|-m)[\ =]?[0-9]+ ]]
    [[ "$line " =~ \ --connect-timeout[\ =][0-9]+ ]]
    [[ "$line " =~ \ --max-filesize[\ =][0-9]+[kKmMgG]?\  ]]
  done < <(command grep '^curl ' "$STUB_LOG")
}

# ---------------------------------------------------------------- repository

@test "CI-T344 choosing a version changes nothing in the repository and leaves no files" {
  releases stable:7.4.1 stable:7.3.12
  git -C "$PREPO" init -q
  # background maintenance would repack the objects under the checksum
  git -C "$PREPO" config maintenance.auto false
  git -C "$PREPO" config gc.auto 0
  git -C "$PREPO" add -A
  git -C "$PREPO" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false \
    commit -q -m base
  local before head
  before=$(tree_checksum "$PREPO")
  head=$(git -C "$PREPO" rev-parse HEAD)
  pick
  expect 7.3.11 maintained series 7.4.1 point 7.3.12
  [[ "$(tree_checksum "$PREPO")" == "$before" ]]
  [[ "$(git -C "$PREPO" rev-parse HEAD)" == "$head" ]]
  [[ -z "$(ls -A "$TMPDIR")" ]]
  [[ -z "$(ls -A "$TEST_ROOT/cwd")" ]]
}

@test "CI-T344 a missing or unusable packaged version is an error" {
  releases stable:7.3.12
  local bad
  for bad in x.y '7.3.11-rc1' '' '7.3.11; x'; do
    echo "packaged: '$bad'" >&2
    make_repo "$bad"
    pick
    assert_refused
  done
  make_repo 7.3.11
  sed -i '/^(define %linux-version /d' "$PREPO/$SCM_REL"
  pick
  assert_refused
  rm -f "${PREPO:?}/${SCM_REL:?}"
  pick
  assert_refused
}

@test "CI-T344 an unreadable linux.scm is an error" {
  [[ "$(id -u)" -ne 0 ]] || skip "root reads any file"
  releases stable:7.3.12
  chmod 000 "$PREPO/$SCM_REL"
  pick
  assert_refused
}
