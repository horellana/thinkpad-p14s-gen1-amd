#!/usr/bin/env bats
# scripts/advance-channel.sh BUNDLE COMMIT REMOTE: the only thing that pushes to
# master.  It pushes exactly COMMIT, only as a fast-forward from its only
# parent, and nothing else.  Exit 0 master is COMMIT, 1 failure, 2 usage,
# 4 master moved.  The remote is a local bare repository; the bundle is made as
# scripts/commit-kernel-update.sh makes it (one head, refs/heads/kernel-update,
# with the base commit as prerequisite).  git is wrapped to log every call.

# status, output and stderr are set by run in the helpers of the same test.
# shellcheck disable=SC2030,SC2031

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  common_setup
  unset "${!GIT_@}"
  export GIT_CONFIG_NOSYSTEM=1
  export GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.invalid
  export GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=fixture@example.invalid

  REMOTE="$TEST_ROOT/remote.git"
  SEED="$TEST_ROOT/seed"
  RUNNER_REPO="$TEST_ROOT/checkout"
  BUNDLE="$TEST_ROOT/update.bundle"

  # master: two commits; beside it a branch and a tag that must not change
  git init -q --bare -b master "$REMOTE"
  git init -q -b master "$SEED"
  copy_repo_tree "$SEED" scripts
  git -C "$SEED" add -A
  git -C "$SEED" commit -q -m first
  OLD=$(git -C "$SEED" rev-parse HEAD)
  git -C "$SEED" commit -q --allow-empty -m base
  BASE=$(git -C "$SEED" rev-parse HEAD)
  git -C "$SEED" push -q "$REMOTE" master "$OLD:refs/heads/keyring" "$OLD:refs/tags/v1"

  # the job's checkout, at the base commit
  git clone -q "$REMOTE" "$RUNNER_REPO"
  COMMIT=$(child_of "$BASE" update)
  make_bundle "$BUNDLE" "$BASE" "$COMMIT"

  REAL_GIT=$(command -v git)
  export REAL_GIT
  export GIT_LOG="$TEST_ROOT/git.log"
  : >"$GIT_LOG"
  unset GIT_WRAPPER_RACE GIT_WRAPPER_HANG
  write_wrappers
}

teardown() {
  common_teardown
}

# git logs "<subcommand><TAB><arguments>".  GIT_WRAPPER_RACE="REPO COMMIT" moves
# REPO's master to COMMIT just before the first push.  GIT_WRAPPER_HANG makes
# every command that talks to a remote hang.  timeout shortens any time limit
# the script sets while GIT_WRAPPER_HANG is set, so that the test is quick.
write_wrappers() {
  mkdir "$TEST_ROOT/bin"
  cat >"$TEST_ROOT/bin/git" <<'WRAPPER'
#!/usr/bin/env bash
args=("$@")
sub=
for ((i = 0; i < ${#args[@]}; i++)); do
  case "${args[i]}" in
    -C | -c) i=$((i + 1)) ;;
    -*) ;;
    *) sub=${args[i]}; break ;;
  esac
done
printf '%s\t%s\n' "$sub" "$*" >>"$GIT_LOG"
if [[ -n "${GIT_WRAPPER_RACE:-}" && "$sub" == push && ! -e "$GIT_LOG.raced" ]]; then
  : >"$GIT_LOG.raced"
  read -r repo commit <<<"$GIT_WRAPPER_RACE"
  "$REAL_GIT" -C "$repo" update-ref refs/heads/master "$commit"
fi
if [[ -n "${GIT_WRAPPER_HANG:-}" && "$*" != *.bundle* ]]; then
  case "$sub" in
    ls-remote | fetch | push | pull | clone) exec sleep 600 ;;
  esac
fi
exec "$REAL_GIT" "$@"
WRAPPER
  REAL_TIMEOUT=$(command -v timeout)
  export REAL_TIMEOUT
  cat >"$TEST_ROOT/bin/timeout" <<'WRAPPER'
#!/usr/bin/env bash
opts=()
while (($# > 0)); do
  case "$1" in
    -k | --kill-after | -s | --signal) opts+=("$1" "$2"); shift 2 ;;
    -*) opts+=("$1"); shift ;;
    *) break ;;
  esac
done
duration=$1
shift
[[ -n "${GIT_WRAPPER_HANG:-}" ]] && duration=3
exec "$REAL_TIMEOUT" "${opts[@]}" "$duration" "$@"
WRAPPER
  chmod +x "$TEST_ROOT/bin/git" "$TEST_ROOT/bin/timeout"
}

# child_of PARENT MESSAGE [PARENT2...]: a commit in the seed repository that
# adds a file on top of PARENT; prints its id.
child_of() {
  local parent=$1 message=$2 tree blob index="$TEST_ROOT/index" p parents=()
  shift 2
  for p in "$parent" "$@"; do parents+=(-p "$p"); done
  blob=$(echo "$message" | git -C "$SEED" hash-object -w --stdin)
  GIT_INDEX_FILE=$index git -C "$SEED" read-tree "$parent^{tree}"
  GIT_INDEX_FILE=$index git -C "$SEED" update-index --add --cacheinfo "100644,$blob,${message// /-}"
  tree=$(GIT_INDEX_FILE=$index git -C "$SEED" write-tree)
  rm -f "$index"
  git -C "$SEED" commit-tree "${parents[@]}" -m "$message" "$tree"
}

# make_bundle OUT PREREQUISITE COMMIT [REF=COMMIT...]
make_bundle() {
  local out=$1 base=$2 commit=$3 extra refs=(refs/heads/kernel-update)
  shift 3
  git -C "$SEED" update-ref refs/heads/kernel-update "$commit"
  for extra in "$@"; do
    git -C "$SEED" update-ref "${extra%%=*}" "${extra#*=}"
    refs+=("${extra%%=*}")
  done
  git -C "$SEED" bundle create -q "$out" "${refs[@]}" "^$base"
  for extra in "$@"; do
    git -C "$SEED" update-ref -d "${extra%%=*}"
  done
  git -C "$SEED" update-ref -d refs/heads/kernel-update
}

remote_refs() { git -C "$REMOTE" for-each-ref --format='%(refname) %(objectname)'; }
remote_master() { git -C "$REMOTE" rev-parse refs/heads/master; }
# set_master COMMIT: move the remote's master, as another push would.
set_master() {
  git -C "$SEED" push -q -f "$REMOTE" "$1:refs/heads/master"
}

# advance [BUNDLE [COMMIT [REMOTE]]]: run the script in the job's checkout.
advance() {
  advance_args "${1-$BUNDLE}" "${2-$COMMIT}" "${3-$REMOTE}"
}

# advance_args ARGS...: fails first if the script is missing, so that "must
# fail" cases cannot pass for that reason.  124 would be the test's time limit.
advance_args() {
  [[ -x "$RUNNER_REPO/scripts/advance-channel.sh" ]] || {
    echo "scripts/advance-channel.sh does not exist or is not executable" >&2
    return 1
  }
  cd "$RUNNER_REPO" || return 1
  PATH="$TEST_ROOT/bin:$PATH" run --separate-stderr "$REAL_TIMEOUT" 180 \
    ./scripts/advance-channel.sh "$@" </dev/null
  cd "$TEST_ROOT" || return 1
  echo "status=$status"
  echo "stdout: $output"
  echo "stderr: $stderr"
  echo "git calls:"
  cat "$GIT_LOG"
}

# assert_no_force: no push in the log forces, deletes or sends more than it
# names.
assert_no_force() {
  local sub args word
  while IFS=$'\t' read -r sub args; do
    [[ "$sub" == push ]] || continue
    for word in $args; do
      case "$word" in
        --force* | --mirror | --delete | --prune | --all | --branches | --tags | --follow-tags | +* | :*)
          echo "forbidden in a push: $word"
          return 1
          ;;
        --*) ;;
        -*f* | -*d*)
          echo "forbidden in a push: $word"
          return 1
          ;;
      esac
    done
  done <"$GIT_LOG"
}

# assert_refused STATUS...: one of those statuses, a message, and the remote as
# it was in $BEFORE.
assert_refused() {
  local s ok=0
  for s in "$@"; do
    [[ "$status" -eq "$s" ]] && ok=1
  done
  ((ok))
  [[ -n "$stderr" ]]
  [[ "$(remote_refs)" == "$BEFORE" ]]
  assert_no_force
}

# only_master_advanced: every other ref is as in $BEFORE and master is COMMIT.
only_master_advanced() {
  local expected=${BEFORE/"refs/heads/master $BASE"/"refs/heads/master $COMMIT"}
  [[ "$(remote_master)" == "$COMMIT" ]]
  diff <(echo "$expected") <(remote_refs)
}

# ---------------------------------------------------------------- fast-forward

@test "CI-T377 master moves to the commit and nothing else on the remote changes" {
  BEFORE=$(remote_refs)
  advance
  [[ "$status" -eq 0 ]]
  [[ -z "$output" ]]
  only_master_advanced
  assert_no_force
}

@test "CI-T377 the remote may be given by the name the checkout knows it by" {
  BEFORE=$(remote_refs)
  advance "$BUNDLE" "$COMMIT" origin
  [[ "$status" -eq 0 ]]
  only_master_advanced
}

@test "CI-T377 tags and branches of the checkout are not pushed, whatever its configuration says" {
  git -C "$RUNNER_REPO" tag -a -m local local-tag "$BASE"
  git -C "$RUNNER_REPO" branch local-branch "$BASE"
  git -C "$RUNNER_REPO" config push.followTags true
  git -C "$RUNNER_REPO" config push.default matching
  BEFORE=$(remote_refs)
  advance "$BUNDLE" "$COMMIT" origin
  [[ "$status" -eq 0 ]]
  only_master_advanced
}

@test "CI-T377 other heads in the bundle are never pushed" {
  local evil
  evil=$(child_of "$BASE" evil)
  make_bundle "$BUNDLE" "$BASE" "$COMMIT" \
    "refs/heads/master-extra=$evil" "refs/heads/keyring=$evil" "refs/tags/v2=$evil"
  BEFORE=$(remote_refs)
  advance
  # refusing such a bundle is as good as taking only the commit from it
  if [[ "$status" -eq 0 ]]; then
    only_master_advanced
  else
    assert_refused 1
  fi
  assert_no_force
}

# ---------------------------------------------------------------- master moved

@test "CI-T378 a commit that reached master first is kept and the exit status is 4" {
  set_master "$(child_of "$BASE" somebody-else)"
  BEFORE=$(remote_refs)
  advance
  assert_refused 4
}

@test "CI-T378 a commit that reaches master just before the push is kept and the exit status is 4" {
  local other
  other=$(child_of "$BASE" somebody-else)
  git -C "$SEED" push -q "$REMOTE" "$other:refs/heads/parking"
  git -C "$REMOTE" update-ref -d refs/heads/parking
  export GIT_WRAPPER_RACE="$REMOTE $other"
  BEFORE=$(remote_refs)
  BEFORE=${BEFORE/"refs/heads/master $BASE"/"refs/heads/master $other"}
  advance
  # the push was tried: the move happened after the script last looked
  [[ -e "$GIT_LOG.raced" ]]
  assert_refused 4
}

@test "CI-T379 a repeated job finds master already at the commit and succeeds" {
  advance
  [[ "$status" -eq 0 ]]
  BEFORE=$(remote_refs)
  [[ "$(remote_master)" == "$COMMIT" ]]
  advance
  [[ "$status" -eq 0 ]]
  [[ "$(remote_refs)" == "$BEFORE" ]]
  assert_no_force
}

# ---------------------------------------------------------------- refusals

@test "CI-T380 a damaged, empty or missing bundle is refused" {
  BEFORE=$(remote_refs)
  head -c "$(($(stat -c %s "$BUNDLE") - 30))" "$BUNDLE" >"$TEST_ROOT/truncated.bundle"
  advance "$TEST_ROOT/truncated.bundle"
  assert_refused 1
  printf 'not a bundle\n' >"$TEST_ROOT/garbage.bundle"
  advance "$TEST_ROOT/garbage.bundle"
  assert_refused 1
  : >"$TEST_ROOT/empty.bundle"
  advance "$TEST_ROOT/empty.bundle"
  assert_refused 1
  advance "$TEST_ROOT/no-such.bundle"
  assert_refused 1
}

@test "CI-T380 a commit that is not in the bundle is refused, even when the checkout has it" {
  local tree local_commit
  tree=$(git -C "$RUNNER_REPO" rev-parse "$BASE^{tree}")
  local_commit=$(git -C "$RUNNER_REPO" commit-tree -p "$BASE" -m local "$tree")
  BEFORE=$(remote_refs)
  advance "$BUNDLE" "$local_commit"
  assert_refused 1
  advance "$BUNDLE" 0123456789012345678901234567890123456789
  assert_refused 1
}

@test "CI-T380 a commit argument that would change what is pushed is refused" {
  BEFORE=$(remote_refs)
  local value
  for value in '' --force "+$COMMIT" "$COMMIT:refs/heads/other" ":refs/heads/keyring" \
    "$COMMIT $OLD" HEAD master; do
    echo "commit '$value'"
    advance "$BUNDLE" "$value"
    assert_refused 1 2
  done
}

@test "CI-T380 a commit whose parent is not master yet is refused, so no second commit slips in" {
  local first second
  first=$(child_of "$BASE" unchecked)
  second=$(child_of "$first" update-on-top)
  make_bundle "$BUNDLE" "$BASE" "$second"
  BEFORE=$(remote_refs)
  advance "$BUNDLE" "$second"
  assert_refused 1 4
}

@test "CI-T380 a commit is refused when master was moved back behind its parent" {
  # git would take this as a fast-forward and bring the removed commit back
  set_master "$OLD"
  BEFORE=$(remote_refs)
  advance
  assert_refused 1 4
}

@test "CI-T380 a commit with two parents is refused" {
  local side merge
  side=$(child_of "$OLD" side)
  merge=$(child_of "$BASE" merge "$side")
  make_bundle "$BUNDLE" "$BASE" "$merge"
  BEFORE=$(remote_refs)
  advance "$BUNDLE" "$merge"
  assert_refused 1 4
}

@test "CI-T380 a remote without master gets no branch" {
  git -C "$REMOTE" update-ref -d refs/heads/master
  BEFORE=$(remote_refs)
  advance
  assert_refused 1 4
}

@test "CI-T380 a wrong number of arguments is a usage error" {
  BEFORE=$(remote_refs)
  advance_args
  assert_refused 2
  advance_args "$BUNDLE" "$COMMIT"
  assert_refused 2
  advance_args "$BUNDLE" "$COMMIT" "$REMOTE" extra
  assert_refused 2
}

# ---------------------------------------------------------------- remote

@test "CI-T381 a remote that cannot be reached is exit 1, not 4" {
  BEFORE=$(remote_refs)
  advance "$BUNDLE" "$COMMIT" "$TEST_ROOT/no-such-repository.git"
  assert_refused 1
  advance "$BUNDLE" "$COMMIT" "file://$TEST_ROOT/no-such-repository.git"
  assert_refused 1
}

@test "CI-T381 a remote that never answers ends the script with exit 1" {
  BEFORE=$(remote_refs)
  export GIT_WRAPPER_HANG=1
  advance
  assert_refused 1
}

@test "CI-T381 a push that the remote rejects while master stays is exit 1, not 4" {
  printf '#!/bin/sh\necho "protected branch" >&2\nexit 1\n' >"$REMOTE/hooks/pre-receive"
  # the pure test environment has no /bin/sh of its own to rely on
  sed -i "1s|.*|#!$(command -v bash)|" "$REMOTE/hooks/pre-receive"
  chmod +x "$REMOTE/hooks/pre-receive"
  BEFORE=$(remote_refs)
  advance
  assert_refused 1
}
