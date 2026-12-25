#!/usr/bin/env bats
# scripts/kernel-watch.sh (kernel release watch) against fixture releases.json
# files served over file://, a copy of the repository with a chosen
# %linux-version, a stateful gh stub (tests/stubs/gh) and the logging curl
# wrapper from the update-linux fixtures. Offline.
#
# Interface under test: KERNEL_WATCH_RELEASES_URL, linux.scm found relative to
# the script's own repo, stdout lines "stable <x.y.z>" / "series <a.b>", issues
# titled "linux <x.y.z> available" / "linux series <a.b> available".

setup() {
  load ../helpers/common
  common_setup
  FX="$REPO_ROOT/tests/fixtures/kernel-watch"
  REAL_CURL=$(command -v curl)
  export REAL_CURL
  export STUB_LOG="$TEST_ROOT/stub.log"
  : >"$STUB_LOG"
  BIN="$TEST_ROOT/bin"
  mkdir -p "$BIN"
  printf '#!/usr/bin/env bash\nexec %q "$@"\n' "$REPO_ROOT/tests/stubs/gh" >"$BIN/gh"
  printf '#!/usr/bin/env bash\nexec %q "$@"\n' "$REPO_ROOT/tests/fixtures/update-linux/bin/curl" >"$BIN/curl"
  chmod +x "$BIN/gh" "$BIN/curl"
  export PATH="$BIN:$PATH"
  export GH_STUB_ISSUES="$TEST_ROOT/issues.tsv"
  : >"$GH_STUB_ISSUES"
  unset GH_STUB_FAIL CURL_STUB_TIMEOUT_MATCH
  WREPO="$TEST_ROOT/repo"
  SCM_REL=channel/thinkpad-p14s-gen1-amd/packages/linux.scm
  make_repo 7.3.6
}

teardown() {
  common_teardown
}

# make_repo VERSION|real: a git repository holding the scripts and linux.scm,
# with %linux-version set to VERSION ("real" keeps the committed value).
# scripts/update-linux.sh is replaced by a tripwire that leaves a marker.
make_repo() {
  local version=$1
  rm -rf "${WREPO:?}"
  copy_repo_tree "$WREPO" scripts "$SCM_REL"
  if [[ "$version" != real ]]; then
    sed -i "s/^(define %linux-version \".*\")\$/(define %linux-version \"$version\")/" "$WREPO/$SCM_REL"
  fi
  printf '#!/usr/bin/env bash\ntouch %q\n' "$TEST_ROOT/update-linux-ran" >"$WREPO/scripts/update-linux.sh"
  chmod +x "$WREPO/scripts/update-linux.sh"
  git -C "$WREPO" init -q
  # Background maintenance would change .git while a test compares it.
  git -C "$WREPO" config maintenance.auto false
  git -C "$WREPO" add -A
  git -C "$WREPO" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m base
}

# watch FIXTURE-NAME|URL: run the script against a fixture (or a full URL).
# Sets $status, $output (stdout) and $stderr. Fails first if the script is
# missing, so that "must fail" cases cannot pass for that reason.
watch() {
  local src=$1
  [[ "$src" == *://* ]] || src="file://$FX/$src"
  [[ -f "$WREPO/scripts/kernel-watch.sh" ]] || {
    echo "scripts/kernel-watch.sh does not exist" >&2
    return 1
  }
  export KERNEL_WATCH_RELEASES_URL="$src"
  run --separate-stderr bash "$WREPO/scripts/kernel-watch.sh"
}

# add_issue STATE NUMBER TITLE [BODY]: append a row to the gh stub state.
add_issue() {
  printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "${4:-}" >>"$GH_STUB_ISSUES"
}

titles() { awk -F '\t' '{ print $3 }' "$GH_STUB_ISSUES"; }
issue_count() { wc -l <"$GH_STUB_ISSUES" | tr -d ' '; }
body_of() { awk -F '\t' -v t="$1" '$3 == t { print $4 }' "$GH_STUB_ISSUES"; }
create_calls() { command grep -c '^gh issue create' "$STUB_LOG" || true; }

assert_no_issue_created() {
  [[ "$(create_calls)" -eq 0 ]]
}

assert_failed_cleanly() {
  [[ "$status" -ne 0 && "$status" -ne 127 ]]
  [[ -n "$stderr" ]]
  assert_no_issue_created
}

# ---------------------------------------------------------------- stub

@test "CI-T24 the gh stub filters by state, honours limit, appends and fails on unknown subcommands" {
  gh=$REPO_ROOT/tests/stubs/gh
  add_issue open 1 "issue A" "body A"
  add_issue closed 2 "issue B" "body B"
  add_issue open 3 "issue C" "body C"

  run "$gh" issue list --json title --jq '.[].title'
  [[ "$status" -eq 0 ]]
  [[ "$output" == $'issue A\nissue C' ]]

  run "$gh" issue list --state closed --json title --jq '.[].title'
  [[ "$output" == "issue B" ]]

  run "$gh" issue list --state all --json title,state --jq '.[] | "\(.state) \(.title)"'
  [[ "$output" == $'OPEN issue A\nCLOSED issue B\nOPEN issue C' ]]

  run "$gh" issue list --state all --limit 2 --json title --jq '.[].title'
  [[ "$output" == $'issue A\nissue B' ]]

  # --search is ignored
  run "$gh" issue list --search 'issue B in:title' --json title --jq '.[].title'
  [[ "$output" == $'issue A\nissue C' ]]

  # default limit is 30, applied to the filtered list
  for n in $(seq 4 40); do add_issue open "$n" "filler $n"; done
  run "$gh" issue list --json number --jq 'length'
  [[ "$output" -eq 30 ]]
  run "$gh" issue list --limit 100 --json number --jq 'length'
  [[ "$output" -eq 39 ]]

  # create appends an open issue and prints a URL
  before=$(issue_count)
  run "$gh" issue create --title "new one" --body "line1
line2"
  [[ "$status" -eq 0 ]]
  [[ "$output" == https://* ]]
  [[ "$(issue_count)" -eq $((before + 1)) ]]
  run "$gh" issue list --limit 100 --json title,body --jq '.[] | select(.title == "new one") | .body'
  [[ "$output" == $'line1\nline2' ]]

  printf 'from file' >"$TEST_ROOT/body.txt"
  run "$gh" issue create -t "second" --body-file "$TEST_ROOT/body.txt"
  [[ "$status" -eq 0 ]]
  run "$gh" issue list --limit 100 --json title,body --jq '.[] | select(.title == "second") | .body'
  [[ "$output" == "from file" ]]

  # failure switches
  GH_STUB_FAIL=list run "$gh" issue list
  [[ "$status" -eq 1 ]]
  before=$(issue_count)
  GH_STUB_FAIL=create run "$gh" issue create --title x --body y
  [[ "$status" -eq 1 ]]
  [[ "$(issue_count)" -eq "$before" ]]

  # unknown subcommands: logged, exit 1
  run "$gh" pr list
  [[ "$status" -eq 1 ]]
  run "$gh" issue close 1
  [[ "$status" -eq 1 ]]
  command grep -q '^gh pr list' "$STUB_LOG"
  command grep -q '^gh issue close 1' "$STUB_LOG"
}

# ---------------------------------------------------------------- stable issue

@test "CI-T25 a newer release of the packaged series opens linux x.y.z available" {
  watch new-patch.json
  [[ "$status" -eq 0 ]]
  [[ "$output" == "stable 7.3.7" ]]
  [[ "$(create_calls)" -eq 1 ]]
  [[ "$(titles)" == "linux 7.3.7 available" ]]
}

@test "CI-T26 versions are compared numerically, not as text (patch level)" {
  make_repo 7.3.9
  watch patch-ten.json
  [[ "$status" -eq 0 ]]
  [[ "$output" == "stable 7.3.10" ]]
  [[ "$(titles)" == "linux 7.3.10 available" ]]
}

@test "CI-T26 versions are compared numerically, not as text (series)" {
  make_repo 7.9.3
  watch series-ten.json
  [[ "$status" -eq 0 ]]
  [[ "$output" == "series 7.10" ]]
  [[ "$(titles)" == "linux series 7.10 available" ]]
}

@test "CI-T27 a two-component packaged version 7.4 sees 7.4.1 as newer" {
  make_repo 7.4
  watch major-minor.json
  [[ "$status" -eq 0 ]]
  [[ "$output" == "stable 7.4.1" ]]
  [[ "$(titles)" == "linux 7.4.1 available" ]]
}

@test "CI-T28 an up-to-date kernel opens no issue and prints nothing" {
  watch up-to-date.json
  [[ "$status" -eq 0 ]]
  [[ -z "$output" ]]
  assert_no_issue_created
  [[ "$(issue_count)" -eq 0 ]]
}

@test "CI-T29 a packaged version newer than the listed one opens no issue" {
  make_repo 7.3.8
  watch new-patch.json
  [[ "$status" -eq 0 ]]
  [[ -z "$output" ]]
  assert_no_issue_created
}

# ---------------------------------------------------------------- series issue

@test "CI-T30 a newer stable series opens linux series x.y available" {
  watch series-new.json
  [[ "$status" -eq 0 ]]
  [[ "$output" == "series 7.4" ]]
  [[ "$(titles)" == "linux series 7.4 available" ]]
}

@test "CI-T30 a new patch release and a new series give two issues and two lines" {
  watch both.json
  [[ "$status" -eq 0 ]]
  [[ "$(printf '%s\n' "$output" | sort)" == $'series 7.4\nstable 7.3.7' ]]
  [[ "$(create_calls)" -eq 2 ]]
  [[ "$(titles | sort)" == $'linux 7.3.7 available\nlinux series 7.4 available' ]]
}

@test "CI-T30 with two newer series only the newest gets the series issue" {
  watch series-skip.json
  [[ "$status" -eq 0 ]]
  [[ "$output" == "series 7.5" ]]
  [[ "$(titles)" == "linux series 7.5 available" ]]
}

@test "CI-T31 a mainline release candidate alone opens no series issue" {
  watch rc-only.json
  [[ "$status" -eq 0 ]]
  [[ -z "$output" ]]
  assert_no_issue_created
}

@test "CI-T32 a final mainline release without a stable x.y.z opens no series issue" {
  watch mainline-final.json
  [[ "$status" -eq 0 ]]
  [[ -z "$output" ]]
  assert_no_issue_created
}

@test "CI-T33 the series issue says the packaged series is end of life" {
  watch eol.json
  [[ "$status" -eq 0 ]]
  [[ "$output" == "series 7.4" ]]
  body=$(body_of "linux series 7.4 available")
  echo "body: $body"
  [[ "${body,,}" == *"end of life"* ]]
  [[ "${body,,}" != *"not listed"* ]]
}

@test "CI-T34 the series issue says the packaged series is not listed" {
  watch unlisted.json
  [[ "$status" -eq 0 ]]
  [[ "$output" == "series 7.4" ]]
  body=$(body_of "linux series 7.4 available")
  echo "body: $body"
  [[ "${body,,}" == *"not listed"* ]]
  [[ "${body,,}" != *"end of life"* ]]
}

# ---------------------------------------------------------------- duplicates

@test "CI-T35 an open issue with the exact title suppresses a new one" {
  add_issue open 1 "linux 7.3.7 available" "already there"
  watch new-patch.json
  [[ "$status" -eq 0 ]]
  assert_no_issue_created
  [[ "$(issue_count)" -eq 1 ]]
}

@test "CI-T35b a closed issue with the exact title suppresses a new one" {
  add_issue closed 1 "linux 7.3.7 available" "skipped by the maintainer"
  watch new-patch.json
  [[ "$status" -eq 0 ]]
  assert_no_issue_created
  [[ "$(issue_count)" -eq 1 ]]
}

@test "CI-T36 two runs against the same issue list leave exactly one issue" {
  watch new-patch.json
  [[ "$status" -eq 0 ]]
  watch new-patch.json
  [[ "$status" -eq 0 ]]
  [[ "$(create_calls)" -eq 1 ]]
  [[ "$(titles | command grep -c -x 'linux 7.3.7 available' || true)" -eq 1 ]]
  [[ "$(issue_count)" -eq 1 ]]
}

@test "CI-T37 issues with a similar title do not suppress the new one" {
  add_issue open 1 "linux 7.3.70 available"
  add_issue open 2 "linux 7.3.7 available again"
  add_issue closed 3 "re: linux 7.3.7 available"
  add_issue closed 4 "linux 7.3.6 available"
  watch new-patch.json
  [[ "$status" -eq 0 ]]
  [[ "$(create_calls)" -eq 1 ]]
  [[ "$(issue_count)" -eq 5 ]]
  [[ "$(titles | tail -n 1)" == "linux 7.3.7 available" ]]
}

@test "CI-T38 an open matching issue beyond the first 30 still suppresses" {
  for n in $(seq 1 44); do add_issue open "$n" "unrelated issue $n"; done
  add_issue open 45 "linux 7.3.7 available"
  watch new-patch.json
  [[ "$status" -eq 0 ]]
  assert_no_issue_created
}

@test "CI-T38 a closed matching issue beyond the first 30 still suppresses" {
  for n in $(seq 1 44); do add_issue open "$n" "unrelated issue $n"; done
  add_issue closed 45 "linux 7.3.7 available"
  watch new-patch.json
  [[ "$status" -eq 0 ]]
  assert_no_issue_created
}

@test "CI-T38b an existing title is found even when the issue list exceeds the pipe buffer" {
  for st in open closed; do
    printf '%s\t1\tlinux 7.3.7 available\t\n' "$st" >"$GH_STUB_ISSUES"
    awk -v pad="$(printf 'x%.0s' $(seq 1 100))" \
      'BEGIN { for (n = 2; n <= 3001; n++) printf "open\t%d\tunrelated issue %d %s\t\n", n, n, pad }' \
      >>"$GH_STUB_ISSUES"
    [[ "$(wc -c <"$GH_STUB_ISSUES")" -gt 200000 ]]
    for run_no in 1 2 3 4 5; do
      : >"$STUB_LOG"
      watch new-patch.json
      echo "state=$st run=$run_no status=$status creates=$(create_calls)"
      [[ "$status" -eq 0 ]]
      assert_no_issue_created
    done
  done
}

# ---------------------------------------------------------------- failures

@test "CI-T39 a failing issue list fails the run without creating issues" {
  export GH_STUB_FAIL=list
  watch new-patch.json
  [[ "$status" -ne 0 && "$status" -ne 127 ]]
  assert_no_issue_created
  [[ "$(issue_count)" -eq 0 ]]
}

@test "CI-T40 a failing issue create fails the run" {
  export GH_STUB_FAIL=create
  watch new-patch.json
  [[ "$status" -ne 0 && "$status" -ne 127 ]]
  [[ "$(issue_count)" -eq 0 ]]
}

@test "CI-T41 an unreachable releases.json fails naming the URL and opens no issue" {
  url="file://$TEST_ROOT/does-not-exist/releases.json"
  watch "$url"
  assert_failed_cleanly
  [[ "$stderr" == *"$url"* ]]
}

@test "CI-T41 a curl timeout fails naming the URL and opens no issue" {
  export CURL_STUB_TIMEOUT_MATCH=new-patch.json
  watch new-patch.json
  assert_failed_cleanly
  [[ "$stderr" == *"file://$FX/new-patch.json"* ]]
  command grep -q '^curl ' "$STUB_LOG"
}

@test "CI-T42 a releases.json that is not JSON fails with an error and opens no issue" {
  watch not-json.txt
  assert_failed_cleanly
  [[ -z "$output" ]]
}

@test "CI-T42 a releases.json without a releases list fails with an error and opens no issue" {
  watch no-releases.json
  assert_failed_cleanly
  [[ -z "$output" ]]
}

@test "CI-T42 a releases.json with only mainline and linux-next entries fails with an error" {
  watch mainline-only.json
  assert_failed_cleanly
  [[ -z "$output" ]]
}

@test "CI-T42 a releases.json with only unparsable versions fails with an error" {
  watch unparsable.json
  assert_failed_cleanly
  [[ -z "$output" ]]
}

@test "CI-T43 the releases.json download has an explicit timeout" {
  watch new-patch.json
  [[ "$status" -eq 0 ]]
  line=$(command grep '^curl ' "$STUB_LOG" | command grep -F "file://$FX/new-patch.json")
  echo "$line"
  [[ "$line" == *" --max-time "* || "$line" == *" -m "* ]]
}

@test "CI-T44 a run that opens an issue changes nothing in the repository and runs nothing else" {
  git -C "$WREPO" status --porcelain >/dev/null
  before=$(tree_checksum "$WREPO")
  refs_before=$(git -C "$WREPO" for-each-ref; git -C "$WREPO" rev-parse HEAD)
  watch new-patch.json
  [[ "$status" -eq 0 ]]
  [[ "$(create_calls)" -eq 1 ]]
  [[ "$(tree_checksum "$WREPO")" == "$before" ]]
  [[ "$(git -C "$WREPO" for-each-ref; git -C "$WREPO" rev-parse HEAD)" == "$refs_before" ]]
  [[ -z "$(git -C "$WREPO" status --porcelain)" ]]
  # only gh issue list / gh issue create
  [[ -z "$(command grep '^gh ' "$STUB_LOG" | command grep -v -e '^gh issue list' -e '^gh issue create' || true)" ]]
  # curl fetched the releases URL and nothing else
  [[ "$(command grep -c '^curl ' "$STUB_LOG")" -eq 1 ]]
  command grep '^curl ' "$STUB_LOG" | command grep -qF "file://$FX/new-patch.json"
  # nothing else on the stub log, and update-linux.sh never ran
  [[ -z "$(command grep -v -e '^gh ' -e '^curl ' "$STUB_LOG" || true)" ]]
  [[ ! -e "$TEST_ROOT/update-linux-ran" ]]
}

@test "CI-T45 a linux.scm without %linux-version fails and opens no issue" {
  sed -i '/^(define %linux-version /d' "$WREPO/$SCM_REL"
  watch new-patch.json
  assert_failed_cleanly
}

@test "CI-T45 an unparsable %linux-version fails and opens no issue" {
  make_repo x.y
  watch new-patch.json
  assert_failed_cleanly
}

@test "CI-T45 a missing linux.scm fails and opens no issue" {
  rm -f "${WREPO:?}/${SCM_REL:?}"
  watch new-patch.json
  assert_failed_cleanly
}

@test "CI-T46 the real linux.scm with a fixture listing its version as newest opens no issue" {
  make_repo real
  version=$(sed -n 's/^(define %linux-version "\(.*\)")$/\1/p' "$REPO_ROOT/$SCM_REL")
  [[ -n "$version" ]]
  jq --arg v "$version" '(.releases[] | select(.moniker == "stable" and .iseol == false)) |= (.version = $v) | .latest_stable.version = $v' \
    "$FX/up-to-date.json" >"$TEST_ROOT/releases-real.json"
  watch "file://$TEST_ROOT/releases-real.json"
  [[ "$status" -eq 0 ]]
  [[ -z "$output" ]]
  assert_no_issue_created
}
