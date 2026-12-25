# shellcheck shell=bash
# status, output and stderr come from bats "run"; EK_* are used by the tests.
# shellcheck disable=SC2034,SC2154
# Fixtures for tests/unit/export-kernel.bats (scripts/export-kernel.sh). Load
# after tests/helpers/common. guix is a stub (bin/): no daemon, no network.
# The script runs from a copy of the repository with one commit of its own, so
# the commit it must record is known; the working directory is another
# repository, so that taking the commit from there is caught.

EK_FIXTURES="$REPO_ROOT/tests/fixtures/export-kernel"
EK_GUIX_COMMIT=abcdefabcdefabcdefabcdefabcdefabcdefabcd

ek_git_init() {
  git -C "$1" init -q -b master
  git -C "$1" add -A
  git -C "$1" -c user.name=test -c user.email=test@example.invalid \
    -c commit.gpgsign=false commit -q --allow-empty -m "$2"
}

# ek_setup: call after common_setup.
ek_setup() {
  export GIT_CONFIG_NOSYSTEM=1 GIT_CEILING_DIRECTORIES="$TEST_ROOT"

  EK_REPO="$TEST_ROOT/repo"
  copy_repo_tree "$EK_REPO" scripts channel
  ek_git_init "$EK_REPO" "repository under test"
  EK_COMMIT=$(git -C "$EK_REPO" rev-parse HEAD)
  mkdir -p "$TEST_ROOT/cwd"
  ek_git_init "$TEST_ROOT/cwd" "unrelated repository"

  EK_SCRIPT="$EK_REPO/scripts/export-kernel.sh"
  EK_OUT="$TEST_ROOT/out"

  # A store item that exists: the one bash comes from.
  EK_ITEM=$(readlink -f "$(command -v bash)")
  EK_ITEM=${EK_ITEM#/gnu/store/}
  EK_ITEM=/gnu/store/${EK_ITEM%%/*}
  [[ -d "$EK_ITEM" ]]

  export PATH="$EK_FIXTURES/bin:$PATH"
  export STUB_LOG="$TEST_ROOT/stub.log"
  : >"$STUB_LOG"
  export STUB_DRY_PATH="$EK_ITEM" STUB_GUIX_COMMIT="$EK_GUIX_COMMIT"
  export STUB_ARCHIVE="$TEST_ROOT/helper-archive" STUB_META="$TEST_ROOT/helper-meta.json"
  printf '(\265/\375 fixture compressed archive\n\0\001\377 end' >"$STUB_ARCHIVE"
  EK_NAR_HASH=sha256:0123456789abcdfghijklmnpqrsvwxyz0123456789abcdfghijk
  EK_NAR_SIZE=123456789
  EK_REFERENCES='["/gnu/store/11111111111111111111111111111111-one-1.0","/gnu/store/22222222222222222222222222222222-two-2.0"]'
  ek_meta "$EK_REFERENCES"
  unset STUB_DRY STUB_DESCRIBE STUB_HELPER
}

# ek_meta REFERENCES: what the stubbed helper prints.
ek_meta() {
  printf '{"nar_hash":"%s","nar_size":%s,"references":%s}\n' \
    "$EK_NAR_HASH" "$EK_NAR_SIZE" "$1" >"$STUB_META"
}

# ek_run ARG...: run the script with ARGs from an unrelated repository. Fails
# the test (instead of reporting status 127) when the script does not exist.
ek_run() {
  if [[ ! -f "$EK_SCRIPT" ]]; then
    echo "scripts/export-kernel.sh does not exist" >&2
    return 1
  fi
  cd "$TEST_ROOT/cwd" || return 1
  run --separate-stderr timeout 60 bash "$EK_SCRIPT" "$@" </dev/null
  echo "exit status: $status"
  echo "stdout: $output"
  echo "stderr: $stderr"
}

ek_logged() { command grep -Eq -- "$1" "$STUB_LOG"; }

# ek_files DIR: every entry under DIR, one relative path per line, sorted.
ek_files() { find "$1" -mindepth 1 -printf '%P\n' | sort; }

# ek_assert_refused: a failure of the script itself, reported on stderr.
ek_assert_refused() {
  [[ "$status" -ne 0 && "$status" -ne 124 && "$status" -ne 126 && "$status" -ne 127 ]] || {
    echo "exit status $status" >&2
    return 1
  }
  [[ -n "$stderr" ]] || {
    echo "nothing was said on stderr" >&2
    return 1
  }
}

# ek_assert_failed: refused, and OUTDIR is absent or holds nothing.
ek_assert_failed() {
  ek_assert_refused || return 1
  [[ ! -e "$EK_OUT" ]] && return 0
  [[ -d "$EK_OUT" && -z "$(ls -A "$EK_OUT")" ]] || {
    echo "left behind in OUTDIR: $(ek_files "$EK_OUT")" >&2
    return 1
  }
}
