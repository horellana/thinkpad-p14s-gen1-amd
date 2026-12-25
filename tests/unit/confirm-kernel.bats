#!/usr/bin/env bats
# scripts/confirm-kernel.sh DESCRIPTION COMMIT SITE_URL looks for a second
# build of the described kernel: the published site, the pull request's run,
# and last its own build. It prints the confirmed hash, or nothing.
# Fixtures: tests/fixtures/confirm-kernel/. gh, guix and curl are stubs; the
# live site is a directory and the signer is the stub of
# tests/fixtures/substitute-site/. What Guix signs and hashes is in
# tests/integration/confirm-kernel.bats.
#
# H1 is the described kernel's hash, H2 another one. By default the site is
# empty, there is no run and the script's own build gives H1.

# Variables and output from "run" are per test in bats.
# shellcheck disable=SC2030,SC2031,SC2154

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  load ../fixtures/substitute-site/common
  load ../fixtures/confirm-kernel/common
  common_setup
  ck_env
  CK_REAL_CURL=$(command -v curl)
  export CK_REAL_CURL
  export PATH="$CK_FIXTURES/unit-bin:$CK_FIXTURES/bin:$PATH"
  export CK_SITE_URL=https://kernels.example/p14s
  export CK_LIVE="$TEST_ROOT/live"
  export CK_BUILD_ARGS="$TEST_ROOT/build.args"
  export SUBSTITUTE_PUBLIC_KEY="$TEST_ROOT/keys/public"
  mkdir -p "$TEST_ROOT/keys"
  echo "fake public key one" >"$SUBSTITUTE_PUBLIC_KEY"
  echo "fake public key two" >"$TEST_ROOT/keys/other"
  echo "fake secret key" >"$TEST_ROOT/keys/secret"

  CK_COMMIT=$(printf '%040d' 0 | tr 0 a)
  OTHER_COMMIT=$(printf '%040d' 0 | tr 0 b)
  H1="sha256:$(printf '%052d' 0 | tr 0 1)"
  H2="sha256:$(printf '%052d' 0 | tr 0 2)"
  P=$(ss_store_path n)
  DESC="$TEST_ROOT/kernel.json"
  ck_description "$P" "$H1" >"$DESC"
  ck_reset
}

teardown() {
  common_teardown
}

# ck_reset: the default world again, for tests that loop over inputs.
ck_reset() {
  rm -rf "${CK_LIVE:?}" "${CK_GH:?}" "${CK_BUILD_ARGS:?}" "$CK_BUILD_ARGS.options"
  mkdir -p "$CK_LIVE" "$CK_GH/artifacts"
  : >"$STUB_LOG"
  unset CK_GH_API_STATUS CK_GH_DOWNLOAD_STATUS CK_GH_HANG STUB_CURL_TIMEOUT
  export CK_BUILD_OUTPUT="$P"$'\n' CK_BUILD_STATUS=0
  export CK_HASH_OUTPUT="${H1#sha256:}"$'\n' CK_HASH_STATUS=0
}

confirm() { ck_run "$DESC" "$CK_COMMIT" "$CK_SITE_URL"; }

# build_gives HASH: what the script's own build hashes to.
build_gives() { export CK_HASH_OUTPUT="${1#sha256:}"$'\n'; }

# pull_request HASH: one run whose artifact holds P with that hash.
pull_request() {
  ck_runs 101
  ck_artifact 101 "$P" "$1"
}

# site HASH [STORE_PATH [PUBLIC_KEY]]: the site's narinfo for P, signed for
# PUBLIC_KEY (default: the trusted one). HASH may hold more narinfo lines.
site() {
  local description="$TEST_ROOT/site.json"
  ck_description "${2:-$P}" "$1" >"$description"
  echo archive >"$TEST_ROOT/site.nar.zst"
  env -u STUB_LOG "$REPO_ROOT/tests/fixtures/substitute-site/bin/guix" repl -- \
    /stub/scripts/lib/substitute-narinfo.scm sign "$TEST_ROOT/keys/secret" \
    "${3:-$SUBSTITUTE_PUBLIC_KEY}" "$description" "$TEST_ROOT/site.nar.zst" \
    nar/x.nar.zst >"$CK_LIVE/$(ss_hash n).narinfo"
}

assert_no_gh() {
  [[ "$(ck_gh_calls)" -eq 0 ]] || { echo "gh was called" >&2; return 1; }
}
assert_no_build() {
  [[ "$(ck_builds)" -eq 0 ]] || { echo "a build was started" >&2; return 1; }
}
assert_built_once() {
  [[ "$(ck_builds)" -eq 1 ]] || { echo "builds: $(ck_builds), want 1" >&2; return 1; }
}

# assert_differs SOURCE_REGEX: exit 3, nothing on stdout, and stderr names the
# store path, both hashes and where the other hash came from.
assert_differs() {
  ck_assert_nothing_printed 3
  local want
  for want in "$P" "${H1#sha256:}" "${H2#sha256:}"; do
    [[ "$stderr" == *"$want"* ]] || { echo "stderr does not name $want" >&2; return 1; }
  done
  [[ "${stderr,,}" =~ $1 ]] || { echo "stderr does not name the source ($1)" >&2; return 1; }
}

# ---------------------------------------------------------------- the site

@test "CI-T240 a kernel the site already offers with this hash is confirmed without gh or a build" {
  site "$H1"
  # Either other source would disagree.
  pull_request "$H2"
  build_gives "$H2"
  confirm
  ck_assert_confirmed "$H1" site
  assert_no_gh
  assert_no_build
}

@test "CI-T241 another hash validly signed by the site is final: exit 3, no other source" {
  site "$H2"
  # Either other source would agree.
  pull_request "$H1"
  confirm
  assert_differs 'site'
  assert_no_gh
  assert_no_build
}

# assert_site_ignored: the next source, the pull request, decided.
assert_site_ignored() {
  pull_request "$H1"
  build_gives "$H2"
  confirm
  ck_assert_confirmed "$H1" pull-request
  [[ "$(ck_count '^gh api ')" -ge 1 ]]
  assert_no_build
}

@test "CI-T242 a missing or unreadable site narinfo goes on to the pull request" {
  echo "no narinfo"
  assert_site_ignored
  ck_reset
  echo "a page instead of a narinfo"
  echo '<html>404</html>' >"$CK_LIVE/$(ss_hash n).narinfo"
  assert_site_ignored
}

@test "CI-T242 a site that times out goes on to the pull request" {
  site "$H2"
  export STUB_CURL_TIMEOUT=1
  assert_site_ignored
}

@test "CI-T242 a narinfo with a bad signature neither confirms nor blocks" {
  local hash
  for hash in "$H1" "$H2"; do
    echo "signed for another key, $hash"
    ck_reset
    site "$hash" "$P" "$TEST_ROOT/keys/other"
    assert_site_ignored

    echo "altered after signing, $hash"
    ck_reset
    site "$hash"
    sed -i 's/^NarSize: .*/NarSize: 1/' "$CK_LIVE/$(ss_hash n).narinfo"
    assert_site_ignored
  done
}

@test "CI-T242 a validly signed narinfo of another store path neither confirms nor blocks" {
  local path hash
  for path in "$(ss_store_path a)" "$(ss_store_path n "$SS_PACKAGE-7.3.7")"; do
    for hash in "$H1" "$H2"; do
      echo "$path $hash"
      ck_reset
      site "$hash" "$path"
      assert_site_ignored
    done
  done
}

@test "CI-T242 a narinfo with a second NarHash line neither confirms nor blocks" {
  local first second
  for first in "$H1" "$H2"; do
    second=$H2
    [[ "$first" != "$H2" ]] || second=$H1
    # After the Signature line it is not signed, and the signature still holds.
    echo "unsigned second line: $first then $second"
    ck_reset
    site "$first"
    echo "NarHash: $second" >>"$CK_LIVE/$(ss_hash n).narinfo"
    assert_site_ignored

    echo "both lines signed: $first then $second"
    ck_reset
    site "$first"$'\n'"NarHash: $second"
    [[ "$(command grep -c '^NarHash: ' "$CK_LIVE/$(ss_hash n).narinfo")" -eq 2 ]]
    assert_site_ignored
  done
}

# ---------------------------------------------------------- the pull request

@test "CI-T243 the same path and hash from the pull request's run confirms without a build" {
  pull_request "$H1"
  build_gives "$H2"
  confirm
  ck_assert_confirmed "$H1" pull-request
  assert_no_build
  [[ "$(ck_downloads 101)" -eq 1 ]]
  local calls want
  calls=$(command grep -A3 '^gh api ' "$STUB_LOG")
  for want in actions/workflows/kernel-build.yml/runs "head_sha=$CK_COMMIT" \
    event=pull_request status=success; do
    [[ "$calls" == *"$want"* ]] || { echo "the query lacks $want" >&2; return 1; }
  done
}

@test "CI-T244 another hash from the pull request's run is final: exit 3 and no build" {
  pull_request "$H2"
  # A build would agree, and so hide the difference.
  confirm
  assert_differs 'pull[- ]request'
  assert_no_build
}

@test "CI-T245 an equal run does not hide a different one, in either order" {
  local order
  for order in "101 102" "102 101"; do
    echo "runs listed: $order (101 equal, 102 different)"
    ck_reset
    # shellcheck disable=SC2086
    ck_runs $order
    ck_artifact 101 "$P" "$H1"
    ck_artifact 102 "$P" "$H2"
    confirm
    assert_differs 'pull[- ]request'
    assert_no_build
  done
}

@test "CI-T245 a difference in the fifth run, or after an expired one, still counts" {
  local id
  ck_runs 101 102 103 104 105
  for id in 101 102 103 104; do ck_artifact "$id" "$P" "$H1"; done
  ck_artifact 105 "$P" "$H2"
  confirm
  assert_differs 'pull[- ]request'
  assert_no_build

  ck_reset
  ck_runs 101 102 103
  ck_artifact 102 "$P" "$H1"
  ck_artifact 103 "$P" "$H2"
  confirm
  assert_differs 'pull[- ]request'
  assert_no_build
}

# assert_falls_to_build: the pull request gave nothing and the own build decided.
assert_falls_to_build() {
  confirm
  ck_assert_confirmed "$H1" build
  [[ "$(ck_gh_calls)" -ge 1 ]]
  assert_built_once
}

# pull_request_lines: the lines of stderr that name the pull request and that a run
# with no pull request run at all does not print. Wording is free.
pull_request_lines() { command grep -iE 'pull[- ]request' <<<"$stderr" || true; }

# assert_build_decides BASELINE: the own build confirmed, and stderr says
# something about the pull request beyond the BASELINE lines.
assert_build_decides() {
  ck_assert_confirmed "$H1" build
  assert_built_once
  command grep -qvxF -f <(printf '%s\n' "$1") <(pull_request_lines) || {
    echo "stderr does not say why the pull request does not confirm" >&2
    return 1
  }
}

# without_runs: the pull request's lines when there is no run to read.
without_runs() {
  ck_reset
  confirm >/dev/null
  ck_assert_confirmed "$H1" build >&2
  pull_request_lines
}

# unreadable KIND ID: make run ID's artifact one that cannot be read.
unreadable() {
  case $1 in
    expired) rm -rf "${CK_GH:?}/artifacts/$2" ;;
    no-description) rm "$CK_GH/artifacts/$2/kernel.json" ;;
    bad-description) echo 'not json' >"$CK_GH/artifacts/$2/kernel.json" ;;
    other-path-equal) ck_artifact "$2" "$(ss_store_path a)" "$H1" ;;
    other-path-different) ck_artifact "$2" "$(ss_store_path a)" "$H2" ;;
  esac
}

@test "CI-T268 one run that cannot be read keeps an equal one from confirming: the build decides" {
  local baseline kind bad good
  baseline=$(without_runs)
  for kind in expired no-description bad-description other-path-equal \
    other-path-different; do
    for bad in 101 102; do
      good=$((203 - bad))
      echo "run $bad is $kind, run $good is equal"
      ck_reset
      ck_runs 101 102
      ck_artifact 101 "$P" "$H1"
      ck_artifact 102 "$P" "$H1"
      unreadable "$kind" "$bad"
      confirm
      assert_build_decides "$baseline"
      # The other run is still looked at: it could have differed.
      [[ "$(ck_downloads "$good")" -eq 1 ]]

      echo "run $bad is $kind, run $good differs"
      ck_artifact "$good" "$P" "$H2"
      rm -f "$CK_BUILD_ARGS"
      : >"$STUB_LOG"
      confirm
      assert_differs 'pull[- ]request'
      assert_no_build
    done
  done
}

@test "CI-T269 a run that cannot be downloaded is named as the reason for building" {
  local baseline kind
  baseline=$(without_runs)
  export CK_TIMEOUT_CAP=3
  for kind in expired fails hangs; do
    echo "download: $kind"
    ck_reset
    pull_request "$H1"
    case $kind in
      expired) unreadable expired 101 ;;
      fails) export CK_GH_DOWNLOAD_STATUS=1 ;;
      hangs) export CK_GH_HANG=download ;;
    esac
    confirm
    assert_build_decides "$baseline"
  done
}

@test "CI-T277 more than five listed runs never confirm, though a difference in the first five blocks" {
  local baseline id
  baseline=$(without_runs)
  ck_reset
  ck_runs 101 102 103 104 105 106
  for id in 101 102 103 104 105 106; do ck_artifact "$id" "$P" "$H1"; done
  confirm
  assert_build_decides "$baseline"
  [[ "$(ck_downloads)" -eq 5 ]]

  echo "the fifth of six differs"
  ck_artifact 105 "$P" "$H2"
  rm -f "$CK_BUILD_ARGS"
  : >"$STUB_LOG"
  confirm
  assert_differs 'pull[- ]request'
  assert_no_build

  echo "five runs, and a sixth entry that is not a pull request run"
  ck_reset
  ck_runs 101 102 103 104 105 106
  for id in 101 102 103 104 105; do ck_artifact "$id" "$P" "$H1"; done
  jq '.workflow_runs[5].event = "push"' "$CK_GH/runs.json" >"$TEST_ROOT/runs"
  cp "$TEST_ROOT/runs" "$CK_GH/runs.json"
  build_gives "$H2"
  confirm
  ck_assert_confirmed "$H1" pull-request
}

@test "CI-T246 a failed or timed out API call leads to the build, whatever it printed" {
  local status
  for status in 1 124; do
    echo "gh api exits $status"
    ck_reset
    pull_request "$H1"
    export CK_GH_API_STATUS=$status
    assert_falls_to_build
    [[ "$(ck_downloads)" -eq 0 ]]
  done
}

@test "CI-T246 an answer that is not a list of runs leads to the build" {
  local answer
  for answer in '' '<html>rate limited</html>' '{"workflow_runs":[{"id":101' \
    '{"message":"Not Found"}' '{"total_count":0,"workflow_runs":[]}'; do
    echo "answer: $answer"
    ck_reset
    printf '%s' "$answer" >"$CK_GH/runs.json"
    ck_artifact 101 "$P" "$H2"
    assert_falls_to_build
  done
}

@test "CI-T246 an expired artifact leads to the build" {
  ck_runs 101
  assert_falls_to_build
  [[ "$(ck_downloads 101)" -eq 1 ]]
}

@test "CI-T246 a failed download leads to the build, whatever it left behind" {
  local hash
  for hash in "$H1" "$H2"; do
    echo "left behind: $hash"
    ck_reset
    pull_request "$hash"
    export CK_GH_DOWNLOAD_STATUS=1
    assert_falls_to_build
  done
}

@test "CI-T247 a run that does not match the query is not downloaded, whatever the answer holds" {
  local hash change
  local changes=(
    ".head_sha = \"$OTHER_COMMIT\""
    '.event = "push"'
    '.event = "workflow_dispatch"'
    '.path = ".github/workflows/ci.yml"'
    '.conclusion = "failure"'
    '.conclusion = "cancelled"'
    '.status = "in_progress" | .conclusion = null'
    '.status = "in_progress"'
    'del(.head_sha)'
  )
  for change in "${changes[@]}"; do
    for hash in "$H1" "$H2"; do
      echo "$change, artifact $hash"
      ck_reset
      pull_request "$hash"
      jq ".workflow_runs[0] |= ($change)" "$CK_GH/runs.json" >"$TEST_ROOT/runs"
      cp "$TEST_ROOT/runs" "$CK_GH/runs.json"
      assert_falls_to_build
      [[ "$(ck_downloads)" -eq 0 ]]
    done
  done
}

@test "CI-T247 beside a matching run, one that does not match is left alone" {
  ck_runs 101 102
  ck_artifact 101 "$P" "$H2"
  ck_artifact 102 "$P" "$H1"
  jq '.workflow_runs[0].event = "push"' "$CK_GH/runs.json" >"$TEST_ROOT/runs"
  cp "$TEST_ROOT/runs" "$CK_GH/runs.json"
  build_gives "$H2"
  confirm
  ck_assert_confirmed "$H1" pull-request
  [[ "$(ck_downloads 101)" -eq 0 ]]
}

@test "CI-T248 an artifact that names another store path is not evidence either way" {
  local path hash
  for path in "$(ss_store_path a)" "$(ss_store_path n "$SS_PACKAGE-7.3.7")"; do
    for hash in "$H1" "$H2"; do
      echo "$path $hash"
      ck_reset
      ck_runs 101
      ck_artifact 101 "$path" "$hash"
      assert_falls_to_build
    done
  done
}

@test "CI-T248 an artifact with a malformed description is not evidence either way" {
  local content good
  good=$(ck_description "$P" "$H2")
  local contents=(
    '' 'not json' "${good%\}*}" "$good $good"
    "$(jq 'del(.nar_hash)' <<<"$good")"
    "$(jq 'del(.store_path)' <<<"$good")"
    "$(jq '.nar_hash = "sha256:abc"' <<<"$good")"
    "$(jq '.nar_hash |= sub("sha256"; "md5")' <<<"$good")"
    "$(jq '.nar_hash += "\nsha256:x"' <<<"$good")"
    "$(jq '.nar_hash = 5' <<<"$good")"
    "[$good]"
  )
  for content in "${contents[@]}"; do
    echo "kernel.json: $content"
    ck_reset
    ck_runs 101
    ck_artifact 101 "$P" "$H1"
    printf '%s' "$content" >"$CK_GH/artifacts/101/kernel.json"
    assert_falls_to_build
  done
  echo "no kernel.json"
  ck_reset
  ck_runs 101
  ck_artifact 101 "$P" "$H1"
  rm "$CK_GH/artifacts/101/kernel.json"
  assert_falls_to_build
}

# ---------------------------------------------------------- the own build

@test "CI-T249 an equal own build confirms, from the official servers only, this checkout and the given cores" {
  export KERNEL_BUILD_CORES=7
  confirm
  ck_assert_confirmed "$H1" build
  assert_built_once

  local -a args words positional=() servers=() load=() cores=()
  local i arg
  mapfile -t args <"$CK_BUILD_ARGS"
  # GUIX_BUILD_OPTIONS come before the command line, so the latter wins.
  read -ra words <"$CK_BUILD_ARGS.options" || true
  args=("${words[@]}" "${args[@]}")
  printf '%s\n' "${args[@]}"
  for ((i = 0; i < ${#args[@]}; i++)); do
    arg=${args[i]}
    case $arg in
      --substitute-urls=*) servers+=("${arg#*=}") ;;
      --substitute-urls) servers+=("${args[++i]}") ;;
      -L | --load-path) load+=("${args[++i]}") ;;
      -L?*) load+=("${arg#-L}") ;;
      --load-path=*) load+=("${arg#*=}") ;;
      --cores=*) cores+=("${arg#*=}") ;;
      --cores | -c) cores+=("${args[++i]}") ;;
      -c?*) cores+=("${arg#-c}") ;;
      -*) echo "unexpected option: $arg" >&2; return 1 ;;
      *) positional+=("$arg") ;;
    esac
  done
  [[ "${#servers[@]}" -eq 1 ]]
  read -ra words <<<"${servers[0]}"
  [[ "$(printf '%s\n' "${words[@]}" | sort)" == \
    $'https://bordeaux.guix.gnu.org\nhttps://ci.guix.gnu.org' ]]
  [[ "${#load[@]}" -eq 1 && "${load[0]}" == "$REPO_ROOT/channel" ]]
  [[ "${#cores[@]}" -ge 1 && "${cores[-1]}" == 7 ]]
  [[ "${positional[*]}" == "$SS_PACKAGE" ]]
}

@test "CI-T250 a different own build exits 3 after that one build" {
  build_gives "$H2"
  confirm
  assert_differs 'build'
  assert_built_once
}

# assert_fails_closed: one build, exit 1, nothing on stdout.
assert_fails_closed() {
  confirm
  ck_assert_nothing_printed 1
  assert_built_once
}

@test "CI-T251 a failed build confirms nothing, even if it printed the path" {
  export CK_BUILD_STATUS=1
  assert_fails_closed
  ck_reset
  export CK_BUILD_STATUS=1 CK_BUILD_OUTPUT=''
  assert_fails_closed
}

@test "CI-T251 a build that prints anything but the described path confirms nothing" {
  local printed other
  other=$(ss_store_path a)
  for printed in '' "$other"$'\n' "$P/bzImage"$'\n' "$P"$'\n'"$other"$'\n' \
    "$other"$'\n'"$P"$'\n' 'error: something'$'\n'; do
    echo "build prints: $printed"
    ck_reset
    export CK_BUILD_OUTPUT="$printed"
    assert_fails_closed
  done
}

@test "CI-T251 a hash command that fails or prints garbage confirms nothing and is no difference" {
  local good=${H1#sha256:} printed
  export CK_HASH_STATUS=1
  assert_fails_closed
  for printed in '' 'error: no such file'$'\n' "${good%?}"$'\n' "${good}1"$'\n' \
    "${good%?}e"$'\n' "$good"$'\n'"$good"$'\n'; do
    echo "hash prints: $printed"
    ck_reset
    export CK_HASH_OUTPUT="$printed"
    assert_fails_closed
  done
}

# ---------------------------------------------------------------- input

# assert_bad_input ARGS...: exit 1, nothing on stdout and nothing called.
assert_bad_input() {
  : >"$STUB_LOG"
  ck_run "$@"
  ck_assert_nothing_printed 1
  [[ ! -s "$STUB_LOG" ]] || { echo "something was called:" >&2; cat "$STUB_LOG" >&2; return 1; }
}

@test "CI-T252 a missing or malformed description is refused before anything is called" {
  local good content bad="$TEST_ROOT/bad.json"
  good=$(cat "$DESC")
  assert_bad_input "$TEST_ROOT/absent.json" "$CK_COMMIT" "$CK_SITE_URL"
  assert_bad_input "$TEST_ROOT/keys" "$CK_COMMIT" "$CK_SITE_URL"
  local contents=(
    '' 'not json' "${good%\}*}" "$good $good" "[$good]"
    "$(jq 'del(.commit)' <<<"$good")"
    "$(jq 'del(.store_path)' <<<"$good")"
    "$(jq 'del(.nar_hash)' <<<"$good")"
    "$(jq '.nar_hash = "sha256:abc"' <<<"$good")"
    "$(jq '.nar_hash += "\nsource=site"' <<<"$good")"
    "$(jq '.store_path += "/bzImage"' <<<"$good")"
    "$(jq '.store_path |= sub("/gnu/store/"; "/gnu/store/../../tmp/")' <<<"$good")"
  )
  for content in "${contents[@]}"; do
    echo "description: $content"
    printf '%s' "$content" >"$bad"
    assert_bad_input "$bad" "$CK_COMMIT" "$CK_SITE_URL"
  done
}

@test "CI-T252 a description of another package or commit is refused before anything is called" {
  local name bad="$TEST_ROOT/bad.json"
  for name in bash-5.1.16 linux-6.12.1 "$SS_PACKAGE" "$SS_PACKAGE-extra-7.3.6" \
    "not-$SS_PACKAGE-7.3.6"; do
    echo "package: $name"
    ck_description "$(ss_store_path n "$name")" "$H1" >"$bad"
    assert_bad_input "$bad" "$CK_COMMIT" "$CK_SITE_URL"
  done
  ck_description "$P" "$H1" "$OTHER_COMMIT" >"$bad"
  assert_bad_input "$bad" "$CK_COMMIT" "$CK_SITE_URL"
}

@test "CI-T252 a bad COMMIT or site URL is refused before anything is called" {
  local commit url bad="$TEST_ROOT/bad.json"
  for commit in '' HEAD "${CK_COMMIT%?}" "${CK_COMMIT}a" "${CK_COMMIT^^}" \
    "$CK_COMMIT&event=push" "$CK_COMMIT"$'\n'; do
    echo "commit: $commit"
    # The description agrees, so only the form of the value is wrong.
    ck_description "$P" "$H1" "$commit" >"$bad"
    assert_bad_input "$bad" "$commit" "$CK_SITE_URL"
  done
  for url in '' kernels.example/p14s ftp://kernels.example/p14s /srv/site; do
    echo "URL: $url"
    assert_bad_input "$DESC" "$CK_COMMIT" "$url"
  done
  assert_bad_input "$DESC" "$CK_COMMIT"
}

# ---------------------------------------------------------------- output

# world NAME: one outcome of the script.
world() {
  ck_reset
  case $1 in
    site-equal) site "$H1" ;;
    site-differs) site "$H2" ;;
    pull-request-equal) pull_request "$H1" ;;
    pull-request-differs) pull_request "$H2" ;;
    api-fails) pull_request "$H1"; export CK_GH_API_STATUS=1 ;;
    download-fails) pull_request "$H1"; export CK_GH_DOWNLOAD_STATUS=1 ;;
    build-equal) ;;
    build-differs) build_gives "$H2" ;;
    build-fails) export CK_BUILD_STATUS=1 ;;
    hash-garbage) export CK_HASH_OUTPUT=garbage ;;
  esac
}

@test "CI-T253 stdout is exactly two lines on success and empty on every failure" {
  local row name status source
  for row in site-equal:0:site pull-request-equal:0:pull-request \
    api-fails:0:build download-fails:0:build build-equal:0:build \
    site-differs:3 pull-request-differs:3 build-differs:3 \
    build-fails:1 hash-garbage:1; do
    IFS=: read -r name status source <<<"$row"
    echo "== $name"
    world "$name"
    confirm
    if ((status == 0)); then
      ck_assert_confirmed "$H1" "$source"
    else
      ck_assert_nothing_printed "$status"
    fi
  done
  : >"$TEST_ROOT/bad.json"
  ck_run "$TEST_ROOT/bad.json" "$CK_COMMIT" "$CK_SITE_URL"
  ck_assert_nothing_printed 1
}

@test "CI-T254 every request to the site has a connect timeout and a total timeout" {
  local name line
  for name in site-equal build-equal; do
    world "$name"
    confirm
    [[ "$status" -eq 0 ]]
    command grep -q '^curl ' "$STUB_LOG"
    while IFS= read -r line; do
      echo "$line"
      [[ "$line " =~ \ --connect-timeout[\ =][1-9] ]]
      [[ "$line " =~ \ (--max-time[\ =]|-[a-zA-Z]*m\ ?)[1-9] ]]
    done < <(command grep '^curl ' "$STUB_LOG")
  done
}

@test "CI-T254 a gh call that never answers is cut off and the build decides" {
  local call
  export CK_TIMEOUT_CAP=3
  for call in api download; do
    echo "gh $call hangs"
    ck_reset
    pull_request "$H2"
    export CK_GH_HANG=$call
    assert_falls_to_build
  done
}
