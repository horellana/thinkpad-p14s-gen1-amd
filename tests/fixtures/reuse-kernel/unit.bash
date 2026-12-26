# shellcheck shell=bash
# status, output and stderr come from bats "run"; the variables are used by the
# tests and the stubs.
# shellcheck disable=SC2034,SC2154
# Fixtures for tests/unit/reuse-kernel.bats. Load after tests/helpers/common and
# tests/fixtures/substitute-site/common.bash and unit.bash (for ss_store_path,
# ss_hash, ss_artifact and ss_edit). The script runs from a copy of the tree in
# which make-substitute-site.sh is a stub (unless rk_real_site_script); guix,
# sudo and timeout are stubs too.

RK_FIXTURES="$REPO_ROOT/tests/fixtures/reuse-kernel"

# rk_setup: call after common_setup.
rk_setup() {
  RK_REPO="$TEST_ROOT/repo"
  copy_repo_tree "$RK_REPO" .guix-channel channel scripts keys
  # The pinned Guix, as a checkout has it.
  mkdir -p "$RK_REPO/ci"
  cp "$REPO_ROOT/ci/channels.lock" "$RK_REPO/ci/channels.lock"
  cp "$RK_FIXTURES/make-substitute-site.sh" "$RK_REPO/scripts/make-substitute-site.sh"
  chmod 755 "$RK_REPO/scripts/make-substitute-site.sh"

  RK_REC="$TEST_ROOT/record"
  # A stored kernel, as actions/cache would restore it.
  SS_ART="$TEST_ROOT/stored-kernel"
  mkdir -p "$RK_REC" "$SS_ART" "$TEST_ROOT/cwd"
  RK_ITEM=$(ss_store_path n)
  RK_URL=https://site.invalid/kernels
  RK_PORT=40123
  RK_SECRET=SECRET-KEY-MARKER-9b2e41
  RK_EXPECTED_OUTPUT="$RK_ITEM"$'\n'
  RK_REAL_TIMEOUT=$(command -v timeout)
  export RK_REPO RK_REC RK_PORT RK_SECRET RK_EXPECTED_OUTPUT RK_REAL_TIMEOUT
  unset RK_EXPECTED_STATUS RK_AUTHORIZE_STATUS RK_SERVER RK_FETCH RK_SITE_STATUS
  export STUB_LOG="$TEST_ROOT/stub.log"
  : >"$STUB_LOG"
  export PATH="$RK_FIXTURES/bin:$PATH"
}

# rk_real_site_script: the copied tree gets the real make-substitute-site.sh.
rk_real_site_script() {
  cp "$REPO_ROOT/scripts/make-substitute-site.sh" "$RK_REPO/scripts/make-substitute-site.sh"
}

# rk_teardown: stop a stub server the script left behind.
rk_teardown() {
  local pid
  [[ -f "${RK_REC:-}/servers" ]] || return 0
  while read -r pid; do
    if command grep -qa 297 "/proc/$pid/cmdline" 2>/dev/null; then
      kill "$pid" 2>/dev/null || true
    fi
  done <"$RK_REC/servers"
}

# rk_run ARGS...: run the copied script from an empty directory, without the
# variables a GitHub runner or a caller may have set. VAR=value words before
# "--" are added to its environment.
rk_run() {
  local environment=()
  while [[ $# -gt 0 && "$1" == *=* ]]; do
    environment+=("$1")
    shift
  done
  [[ "${1-}" != -- ]] || shift
  [[ -f "$RK_REPO/scripts/reuse-kernel.sh" ]] || {
    echo "scripts/reuse-kernel.sh does not exist" >&2
    return 1
  }
  cd "$TEST_ROOT/cwd" || return 1
  run --separate-stderr env -u SUBSTITUTE_EXPECTED_PATH -u SUBSTITUTE_PUBLIC_KEY \
    -u SUBSTITUTE_CONFIRMED_HASH -u SUBSTITUTE_GUIX_COMMIT \
    -u GITHUB_STEP_SUMMARY -u GITHUB_ENV \
    -u GITHUB_OUTPUT "${environment[@]}" \
    "$RK_REAL_TIMEOUT" -k 5 180 bash "$RK_REPO/scripts/reuse-kernel.sh" "$@" </dev/null
}

rk_published() { rk_run published "$RK_URL"; }

rk_stored() { rk_run stored "$SS_ART"; }

# rk_assert_stdout LINE...: the last run succeeded and printed exactly these
# lines, in any order.
rk_assert_stdout() {
  [[ "$status" -eq 0 && "$(sort <<<"$output")" == "$(printf '%s\n' "$@" | sort)" ]] || {
    printf 'exit status %s\nstdout:\n%s\nexpected:\n' "$status" "$output" >&2
    printf '%s\n' "$@" >&2
    printf 'stderr:\n%s\nlog:\n' "$stderr" >&2
    cat "$STUB_LOG" >&2
    return 1
  }
}

# rk_assert_published SOURCE
rk_assert_published() {
  rk_assert_stdout "store_path=$RK_ITEM" "store_hash=$(ss_hash n)" "source=$1"
}

# rk_count REGEX: the lines of the log that match.
rk_count() { command grep -cE "$1" "$STUB_LOG" || true; }

# rk_line REGEX: the number of the first log line that matches; fails if none.
rk_line() {
  local found
  found=$(command grep -nE -m1 "$1" "$STUB_LOG") || {
    echo "not in the log: $1" >&2
    cat "$STUB_LOG" >&2
    return 1
  }
  echo "${found%%:*}"
}

rk_authorizations() { find "$RK_REC" -name 'authorized.*' | wc -l; }

rk_assert_nothing_authorized() {
  [[ "$(rk_authorizations)" -eq 0 && "$(rk_count '^sudo |^guix archive')" -eq 0 ]] || {
    echo "something was authorized:" >&2
    cat "$STUB_LOG" >&2
    return 1
  }
}

# rk_assert_no_server: every server the script started is gone.
rk_assert_no_server() {
  local pid i state
  [[ -f "$RK_REC/servers" ]] || return 0
  while read -r pid; do
    for ((i = 0; i < 50; i++)); do
      state=$(sed 's/^.*) //; s/ .*//' "/proc/$pid/stat" 2>/dev/null) || break
      [[ -n "$state" && "$state" != Z ]] || break
      sleep 0.1
    done
    ((i < 50)) || {
      echo "the server (process $pid) is still running" >&2
      return 1
    }
  done <"$RK_REC/servers"
}

# rk_forget: drop the records of the previous run, for tests that loop.
rk_forget() {
  rk_teardown
  rm -rf "${RK_REC:?}"
  mkdir -p "$RK_REC"
  : >"$STUB_LOG"
}
