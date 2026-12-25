# shellcheck shell=bash
# status and stderr come from bats "run"; the CK_* variables are for the tests.
# shellcheck disable=SC2034,SC2154
# Shared by the unit and integration tests of scripts/confirm-kernel.sh.
# Load after tests/helpers/common and ../substitute-site/common.

CK_FIXTURES="$REPO_ROOT/tests/fixtures/confirm-kernel"
CK_SCRIPT="$REPO_ROOT/scripts/confirm-kernel.sh"

# ck_env: the state of the gh stub and the script's environment. Call after
# common_setup.
ck_env() {
  CK_REAL_TIMEOUT=$(command -v timeout)
  CK_STDOUT="$TEST_ROOT/stdout"
  export CK_REAL_TIMEOUT
  export CK_GH="$TEST_ROOT/gh"
  export STUB_LOG="$TEST_ROOT/stub.log"
  export GH_TOKEN=test-token GITHUB_REPOSITORY=owner/repo
  mkdir -p "$CK_GH/artifacts" "$TEST_ROOT/cwd"
  : >"$STUB_LOG"
  unset CK_GH_API_STATUS CK_GH_DOWNLOAD_STATUS CK_GH_HANG CK_BUILD_OUTPUT \
    CK_BUILD_STATUS CK_HASH_OUTPUT CK_HASH_STATUS CK_TIMEOUT_CAP \
    STUB_CURL_TIMEOUT GUIX_BUILD_OPTIONS KERNEL_BUILD_CORES
}

# ck_run ARGS...: run the script from an empty directory. Its stdout is kept
# byte for byte in CK_STDOUT (and in output). Fails the test, instead of
# reporting status 127, when the script does not exist.
ck_run() {
  if [[ ! -f "$CK_SCRIPT" ]]; then
    echo "scripts/confirm-kernel.sh does not exist" >&2
    return 1
  fi
  # A new directory each time: the script's caller owes it nothing.
  CK_CWD=$(mktemp -d "$TEST_ROOT/cwd/run.XXXXXX")
  cd "$CK_CWD" || return 1
  # shellcheck disable=SC2016
  run --separate-stderr "$CK_REAL_TIMEOUT" 60 bash -c \
    'out=$1; shift; exec bash "$@" >"$out"' _ "$CK_STDOUT" "$CK_SCRIPT" "$@" </dev/null
  output=$(cat "$CK_STDOUT")
  echo "exit status: $status"
  echo "stdout: $output"
  echo "stderr: $stderr"
}

# ck_assert_confirmed HASH SOURCE: exit 0 and exactly the two lines on stdout.
ck_assert_confirmed() {
  [[ "$status" -eq 0 ]] || {
    echo "want exit 0, got $status" >&2
    return 1
  }
  printf 'nar_hash=%s\nsource=%s\n' "$1" "$2" | cmp - "$CK_STDOUT" || {
    echo "stdout is not nar_hash=$1, source=$2" >&2
    return 1
  }
}

# ck_assert_nothing_printed STATUS: that exit status, a message on stderr and
# not one byte on stdout.
ck_assert_nothing_printed() {
  [[ "$status" -eq "$1" ]] || {
    echo "want exit $1, got $status" >&2
    return 1
  }
  [[ -n "$stderr" ]] || {
    echo "nothing on stderr" >&2
    return 1
  }
  [[ ! -s "$CK_STDOUT" ]] || {
    echo "stdout is not empty:" >&2
    cat "$CK_STDOUT" >&2
    return 1
  }
}

ck_count() { command grep -c -- "$1" "$STUB_LOG" || true; }
ck_gh_calls() { ck_count '^gh '; }
ck_builds() { ck_count '^guix build '; }
ck_downloads() { ck_count "^gh run download ${1:-}"; }

# ck_run_json ID...: the API's answer listing these runs, each a successful
# pull request run of kernel-build.yml for CK_COMMIT.
ck_runs() {
  jq -n --arg sha "$CK_COMMIT" '{
    total_count: ($ARGS.positional | length),
    workflow_runs: [$ARGS.positional[] | {
      id: tonumber, head_sha: $sha, event: "pull_request", status: "completed",
      conclusion: "success", path: ".github/workflows/kernel-build.yml"}]}' \
    --args "$@" >"$CK_GH/runs.json"
}

# ck_artifact ID STORE_PATH NAR_HASH: run ID's artifact "kernel".
ck_artifact() {
  mkdir -p "$CK_GH/artifacts/$1"
  ck_description "$2" "$3" >"$CK_GH/artifacts/$1/kernel.json"
  echo "archive" >"$CK_GH/artifacts/$1/kernel.nar.zst"
}

# ck_description STORE_PATH NAR_HASH [COMMIT]: a kernel.json on stdout.
ck_description() {
  jq -n --arg store_path "$1" --arg nar_hash "$2" --arg commit "${3:-$CK_COMMIT}" \
    '{commit: $commit, guix_commit: ("b" * 40), store_path: $store_path,
      nar_hash: $nar_hash, nar_size: 4096, archive_sha256: ("0" * 64),
      archive_size: 100, references: []}'
}
