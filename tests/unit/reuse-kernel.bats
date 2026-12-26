#!/usr/bin/env bats
# scripts/reuse-kernel.sh gets an already built kernel into the store, or says
# that the build stage will have to compile it:
#   published SITE_URL       ask the substitute site for this commit's kernel
#   stored DIR               offer the kernel kept from an earlier run
#   report STORE_PATH SOURCE write where the kernel came from to the summary
# Fixtures: tests/fixtures/reuse-kernel/ (guix, sudo, timeout and
# make-substitute-site.sh are stubs). The real helpers, signer and daemon are in
# tests/integration/reuse-kernel.bats.

# Variables and output from "run" are per test in bats.
# shellcheck disable=SC2030,SC2031,SC2154

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  load ../fixtures/substitute-site/common
  load ../fixtures/substitute-site/unit
  load ../fixtures/reuse-kernel/unit
  common_setup
  rk_setup
}

teardown() {
  rk_teardown
  common_teardown
}

# ---------------------------------------------------------------- published

@test "CI-T200 a kernel the site offers is reported as downloaded, after authorizing only the repository key" {
  rk_published
  rk_assert_published downloaded

  [[ "$(rk_authorizations)" -eq 1 ]]
  cmp "$RK_REPO/keys/substitutes.pub" "$RK_REC/authorized.1"
  command grep -qxF "sudo $RK_FIXTURES/bin/guix archive --authorize" "$STUB_LOG"
  # Only this path, from only this URL.
  [[ "$(cat "$RK_REC/fetches")" == "$RK_URL $RK_ITEM" ]]
  local authorize fetch
  authorize=$(rk_line '^guix archive --authorize')
  fetch=$(rk_line 'fetch-item\.scm ')
  ((authorize < fetch))
}

@test "CI-T201 a fetch that fails means the kernel will be compiled" {
  export RK_FETCH=fail
  rk_published
  [[ "$(cat "$RK_REC/fetches")" == "$RK_URL $RK_ITEM" ]]
  rk_assert_published compiled
}

@test "CI-T201 a fetch that does not end is stopped by the time limit and the kernel will be compiled" {
  export RK_FETCH=hang
  rk_published
  [[ "$(cat "$RK_REC/fetches")" == "$RK_URL $RK_ITEM" ]]
  rk_assert_published compiled
}

@test "CI-T202 a key that cannot be authorized means compiling, without asking the site" {
  export RK_AUTHORIZE_STATUS=1
  rk_published
  rk_assert_published compiled
  [[ "$(rk_authorizations)" -eq 1 ]]
  [[ "$(rk_count 'fetch-item\.scm')" -eq 0 ]]
}

# assert_no_path: published failed without a result and without trusting a key.
assert_no_path() {
  [[ "$(rk_count 'expected-kernel\.scm')" -ge 1 ]] || {
    echo "the path helper was not run" >&2
    return 1
  }
  [[ "$status" -eq 1 && -z "$output" && -n "$stderr" ]] || {
    echo "exit status $status, stdout '$output', stderr '$stderr'" >&2
    return 1
  }
  rk_assert_nothing_authorized
  [[ "$(rk_count 'fetch-item\.scm')" -eq 0 ]]
}

@test "CI-T203 published fails without output when the store path helper fails" {
  export RK_EXPECTED_STATUS=1
  rk_published
  assert_no_path
}

@test "CI-T203 published fails without output when the helper prints anything but one kernel path" {
  local printed
  for printed in "" $'\n' "$RK_ITEM"$'\n'"$(ss_store_path a)"$'\n' \
    "$(ss_store_path n bash-5.1.16)"$'\n' "error: no such package"$'\n' \
    "$RK_ITEM/bzImage"$'\n'; do
    echo "helper prints: '$printed'"
    rk_forget
    export RK_EXPECTED_OUTPUT="$printed"
    rk_published
    assert_no_path
  done
}

# usage_error ARG...: exit 1, a message, no result and nothing called.
usage_error() {
  echo "arguments: $*"
  rk_forget
  rk_run "$@" || return 1
  [[ "$status" -eq 1 && -z "$output" && -n "$stderr" ]] || {
    echo "exit status $status, stdout '$output', stderr '$stderr'" >&2
    return 1
  }
  [[ ! -s "$STUB_LOG" ]] || {
    echo "called: $(cat "$STUB_LOG")" >&2
    return 1
  }
}

@test "CI-T204 a wrong mode or number of arguments is refused before anything is called" {
  ss_artifact n
  usage_error
  usage_error frob
  usage_error frob "$RK_URL"
  usage_error published
  usage_error published "$RK_URL" extra
  usage_error stored
  usage_error stored "$SS_ART" extra
  usage_error report
  usage_error report "$RK_ITEM"
  usage_error report "$RK_ITEM" reused extra
}

@test "CI-T204 a site URL of another scheme is refused before anything is called" {
  local url
  for url in "" site.invalid/kernels ftp://site.invalid/kernels \
    ssh://site.invalid/kernels https:/site.invalid; do
    usage_error published "$url"
  done
}

@test "CI-T205 no mode runs guix build or writes GITHUB_ENV" {
  local env_file="$TEST_ROOT/github_env" log="$TEST_ROOT/all.log" mode
  : >"$env_file"
  : >"$log"
  ss_artifact n
  for mode in ok fail; do
    echo "fetch: $mode"
    rk_forget
    rk_run GITHUB_ENV="$env_file" RK_FETCH="$mode" -- published "$RK_URL"
    [[ "$status" -eq 0 ]]
    cat "$STUB_LOG" >>"$log"
    rk_forget
    rk_run GITHUB_ENV="$env_file" RK_FETCH="$mode" -- stored "$SS_ART"
    [[ "$status" -eq 0 ]]
    cat "$STUB_LOG" >>"$log"
  done
  rk_forget
  rk_run GITHUB_ENV="$env_file" -- report "$RK_ITEM" reused
  [[ "$status" -eq 0 ]]
  cat "$STUB_LOG" >>"$log"

  run command grep -E '^guix build|^sudo [^ ]+ build' "$log"
  echo "$output"
  [[ "$status" -eq 1 ]]
  [[ -f "$env_file" && ! -s "$env_file" ]]
}

# ---------------------------------------------------------------- stored

@test "CI-T206 a good stored kernel is laid out, signed for, served on loopback, fetched and reported as reused" {
  ss_artifact n
  rk_stored
  rk_assert_stdout source=reused

  # The site script got a copy of the stored kernel, an absent or empty output
  # directory and an empty live site.
  local args
  mapfile -t args <"$RK_REC/site.args"
  [[ "${args[0]}" != "$SS_ART" ]]
  diff -r "$SS_ART" "$RK_REC/site.input"
  [[ ! -e "$RK_REC/site.out-not-empty" && ! -e "$RK_REC/site.live-not-empty" ]]

  # What is served is that site, and it is where this kernel is asked for.
  [[ "$(cat "$RK_REC/served.dir")" == "${args[2]}" ]]
  local url item
  read -r url item <"$RK_REC/fetches"
  [[ "$url" =~ ^http://127\.0\.0\.1:$RK_PORT/?$ && "$item" == "$RK_ITEM" ]]
  [[ "$(wc -l <"$RK_REC/fetches")" -eq 1 ]]

  # The temporary key is trusted only once the site script accepted the kernel.
  [[ "$(rk_authorizations)" -eq 1 ]]
  cmp "$RK_REC/site.public-key" "$RK_REC/authorized.1"
  local site authorize serve fetch
  site=$(rk_line '^site ')
  authorize=$(rk_line '^guix archive --authorize')
  serve=$(rk_line 'serve-directory\.scm ')
  fetch=$(rk_line 'fetch-item\.scm ')
  ((site < authorize && authorize < serve && serve < fetch))
  rk_assert_no_server
}

# assert_compiled: stored gave up, trusting nothing.
assert_compiled() {
  rk_assert_stdout source=compiled &&
    rk_assert_nothing_authorized &&
    [[ "$(rk_count 'serve-directory\.scm|fetch-item\.scm')" -eq 0 ]]
}

@test "CI-T207 a missing or empty stored directory means compiling" {
  rm -rf "${SS_ART:?}"
  rk_stored
  assert_compiled
  mkdir "$SS_ART"
  rk_stored
  assert_compiled
}

@test "CI-T207 a stored directory lacking the archive or the description means compiling" {
  local file
  for file in kernel.nar.zst kernel.json; do
    echo "without $file"
    rk_forget
    ss_artifact n
    rm "${SS_ART:?}/$file"
    rk_stored
    assert_compiled
  done
}

@test "CI-T208 a stored kernel the site script refuses means compiling, with nothing authorized or served" {
  ss_artifact n
  export RK_SITE_STATUS=1
  rk_stored
  [[ "$(rk_count '^site ')" -eq 1 ]]
  assert_compiled
}

@test "CI-T209 a stored kernel of another store path means compiling, without making a key" {
  local path
  for path in "$(ss_store_path a)" \
    "$(ss_store_path n linux-thinkpad-p14s-gen1-amd-7.3.7)"; do
    echo "description names $path"
    rk_forget
    ss_artifact n
    ss_edit ".store_path = \"$path\""
    rk_stored
    assert_compiled
    [[ "$(rk_count 'key-pair\.scm')" -eq 0 ]]
  done
}

@test "CI-T209 a description that is not JSON means compiling, without making a key" {
  ss_artifact n
  echo '<html>not json</html>' >"$SS_ART/kernel.json"
  rk_stored
  assert_compiled
  [[ "$(rk_count 'key-pair\.scm')" -eq 0 ]]
}

@test "CI-T210 a server that fails to start means compiling, with no server left" {
  ss_artifact n
  export RK_SERVER=exits
  rk_stored
  [[ "$(rk_count 'serve-directory\.scm ')" -eq 1 ]]
  rk_assert_stdout source=compiled
  [[ "$(rk_count 'fetch-item\.scm')" -eq 0 ]]
  rk_assert_no_server
}

@test "CI-T210 a server that never listens does not hang the run and is stopped" {
  ss_artifact n
  export RK_SERVER=silent
  rk_stored
  [[ -s "$RK_REC/servers" ]]
  rk_assert_stdout source=compiled
  [[ "$(rk_count 'fetch-item\.scm')" -eq 0 ]]
  rk_assert_no_server
}

@test "CI-T210 a fetch that fails from the local server means compiling, with no server left" {
  ss_artifact n
  export RK_FETCH=fail
  rk_stored
  [[ -s "$RK_REC/servers" && -s "$RK_REC/fetches" ]]
  rk_assert_stdout source=compiled
  rk_assert_no_server
}

@test "CI-T211 the site script gets a temporary key and the description's hash, and the key is gone afterwards" {
  ss_artifact n
  # Values a caller could leave in the environment must not be used.
  rk_run SUBSTITUTE_PUBLIC_KEY="$RK_REPO/keys/substitutes.pub" \
    SUBSTITUTE_CONFIRMED_HASH="sha256:stale" -- stored "$SS_ART"
  rk_assert_stdout source=reused

  local args key_dir
  mapfile -t args <"$RK_REC/site.args"
  key_dir=$(cat "$RK_REC/key.dir")
  [[ "${args[1]}" == "$key_dir/key.sec" ]]
  [[ "$(cat "$RK_REC/site.public-key")" == "(public-key temporary)" ]]
  [[ "$(cat "$RK_REC/site.confirmed-hash")" == "$(jq -r .nar_hash "$SS_ART/kernel.json")" ]]
  [[ "$(cat "$RK_REC/site.key-mode")" == 600 ]]

  # Only the temporary key is trusted.
  [[ "$(rk_authorizations)" -eq 1 ]]
  [[ "$(cat "$RK_REC/authorized.1")" == "(public-key temporary)" ]]

  [[ ! -e "$key_dir/key.sec" ]]
  [[ "$output$stderr" != *"$RK_SECRET"* ]]
  run command grep -rlF --exclude-dir=record "$RK_SECRET" "$TEST_ROOT"
  echo "$output"
  [[ "$status" -eq 1 ]]
}

@test "CI-T212 the stored directory is left as it was and no temporary file remains, on success and failure" {
  local row before args used
  ss_artifact n
  before=$(tree_checksum "$SS_ART")
  for row in none: RK_SITE_STATUS:1 RK_SERVER:exits RK_SERVER:silent RK_FETCH:fail; do
    echo "case $row"
    rk_forget
    rk_run "${row%%:*}=${row#*:}" -- stored "$SS_ART"
    if [[ "$row" == none: ]]; then
      rk_assert_stdout source=reused
    else
      rk_assert_stdout source=compiled
    fi
    [[ "$(tree_checksum "$SS_ART")" == "$before" ]]
    [[ -z "$(ls -A "$TMPDIR")" ]]
    # Wherever the script put them.
    mapfile -t args <"$RK_REC/site.args"
    for used in "${args[0]}" "${args[2]}" "${args[3]#file://}" "$(cat "$RK_REC/key.dir")"; do
      [[ ! -e "$used" ]] || {
        echo "left behind: $used" >&2
        return 1
      }
    done
  done
}

# ----------------------------------- an older Guix pin (CI-T448 and CI-T449)
# With the real site script. The stored kernel was built before the pin moved;
# no Guix of that commit can be set up here.

OLDER_GUIX=1111111111111111111111111111111111111111

# older_artifact: a stored kernel of this checkout's path, from the older Guix.
older_artifact() {
  [[ "$(ss_pinned_guix)" != "$OLDER_GUIX" ]]
  ss_artifact n
  ss_edit ".guix_commit = \"$OLDER_GUIX\""
}

@test "CI-T448 a kernel stored under an older Guix pin, with this checkout's path, is obtained and its files are not changed" {
  local before url item
  rk_real_site_script
  # stored under the current pin it is obtained: the set-up works
  ss_artifact n
  rk_stored
  rk_assert_stdout source=reused

  rk_forget
  older_artifact
  before=$(tree_checksum "$SS_ART")
  rk_stored
  rk_assert_stdout source=reused
  read -r url item <"$RK_REC/fetches"
  [[ "$url" =~ ^http://127\.0\.0\.1:$RK_PORT/?$ && "$item" == "$RK_ITEM" ]]
  [[ "$(cat "$RK_REC/authorized.1")" == "(public-key temporary)" ]]
  [[ "$(tree_checksum "$SS_ART")" == "$before" ]]
  [[ "$(jq -r .guix_commit "$SS_ART/kernel.json")" == "$OLDER_GUIX" ]]
}

@test "CI-T449 a kernel stored under an older Guix pin with another store path is still refused" {
  local path
  rk_real_site_script
  for path in "$(ss_store_path a)" \
    "$(ss_store_path n linux-thinkpad-p14s-gen1-amd-7.3.7)"; do
    echo "description names $path"
    rk_forget
    older_artifact
    ss_edit ".store_path = \"$path\""
    rk_stored
    assert_compiled
  done
}

@test "CI-T449 a kernel stored under an older Guix pin with a damaged archive is still refused" {
  rk_real_site_script
  older_artifact
  # the same size, another content
  printf 'X' | dd of="$SS_ART/kernel.nar.zst" bs=1 seek=3 conv=notrunc status=none
  rk_stored
  assert_compiled
}

# ---------------------------------------------------------------- report

# The words for each source.
RK_TEXTS=(compiled "downloaded from the site" "reused from an earlier run")

# assert_reports LINE TEXT: LINE names the kernel and says TEXT and no other.
assert_reports() {
  local text rest
  [[ "$1" == *"$RK_ITEM"* && "$1" == *"$2"* ]] || {
    echo "line '$1' does not say '$2' of $RK_ITEM" >&2
    return 1
  }
  rest=${1//"$RK_ITEM"/}
  for text in "${RK_TEXTS[@]}"; do
    [[ "$text" == "$2" || "$rest" != *"$text"* ]] || {
      echo "line '$1' also says '$text'" >&2
      return 1
    }
  done
}

# source:text
RK_SOURCES=("compiled:compiled" "downloaded:downloaded from the site"
  "reused:reused from an earlier run" ":compiled" "banana:compiled")

@test "CI-T213 report appends one line with the path and the source to the run's summary" {
  local row summary="$TEST_ROOT/summary"
  for row in "${RK_SOURCES[@]}"; do
    echo "source '${row%%:*}'"
    echo "earlier line" >"$summary"
    rk_run GITHUB_STEP_SUMMARY="$summary" -- report "$RK_ITEM" "${row%%:*}"
    [[ "$status" -eq 0 && -z "$output" ]]
    cat "$summary"
    [[ "$(wc -l <"$summary")" -eq 2 && "$(head -n 1 "$summary")" == "earlier line" ]]
    assert_reports "$(tail -n 1 "$summary")" "${row#*:}"
  done
}

@test "CI-T213 report prints its line when there is no summary file" {
  local row
  for row in "${RK_SOURCES[@]}"; do
    echo "source '${row%%:*}'"
    rk_run report "$RK_ITEM" "${row%%:*}"
    [[ "$status" -eq 0 && "${#lines[@]}" -eq 1 ]]
    assert_reports "$output" "${row#*:}"
  done
}
