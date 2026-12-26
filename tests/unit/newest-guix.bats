#!/usr/bin/env bats
# Each test is a subshell, and the hostile arguments are single-quoted on purpose.
# shellcheck disable=SC2016,SC2030,SC2031
# scripts/newest-guix.sh OUT_DIR [COMMIT]: resolves Guix's newest commit (or
# takes COMMIT) and writes OUT_DIR/{commit,channels.scm,bin/guix}. Offline: git,
# guix and timeout are stubs from tests/fixtures/newest-guix/bin, and the script
# runs from a copy of the repository.
#
# Interface under test: NEWEST_GUIX_LOCK (default ci/channels.lock of the
# script's repository), the commit on stdout, exit 0, 1 or 2, nothing left
# behind on failure, and the guix wrapper.

NEW=abcdef0123456789abcdef0123456789abcdef01
OLD=1111111111111111111111111111111111111111

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  common_setup
  FX="$REPO_ROOT/tests/fixtures/newest-guix"
  URL=https://git.fixture.invalid/guix.git
  REAL_TIMEOUT=$(command -v timeout)
  REAL_SLEEP=$(command -v sleep)
  REAL_GIT=$(command -v git)
  export REAL_TIMEOUT REAL_SLEEP
  export NG_SLEEPS="$TEST_ROOT/sleeps"
  : >"$NG_SLEEPS"
  unset XDG_CACHE_HOME NG_REAL_GIT NG_FAIL NG_HANG_SUB
  export NG_GIT_CALLS="$TEST_ROOT/git-calls"
  export NG_GUIX_CALLS="$TEST_ROOT/guix-calls"
  export NG_ANSWER="$TEST_ROOT/answer"
  unset NG_GIT_STDERR NG_GIT_EXIT NG_GIT_HANG NG_GUIX_EXIT NG_LIMIT
  export NEWEST_GUIX_LOCK="$FX/channels.lock"
  mkdir -p "$NG_GIT_CALLS" "$NG_GUIX_CALLS" "$TEST_ROOT/net" "$TEST_ROOT/cwd"
  local tool
  for tool in curl wget; do
    printf '#!/usr/bin/env bash\ntouch %q\nexit 97\n' "$TEST_ROOT/net-used" >"$TEST_ROOT/net/$tool"
    chmod 755 "$TEST_ROOT/net/$tool"
  done
  export PATH="$FX/bin:$TEST_ROOT/net:$PATH"
  answer "$NEW"$'\trefs/heads/master\n'
  WREPO="$TEST_ROOT/repo"
  copy_repo_tree "$WREPO" scripts ci
  SCRIPT="$WREPO/scripts/newest-guix.sh"
  OUT="$TEST_ROOT/out"
  cd "$TEST_ROOT/cwd" || return 1
}

teardown() {
  common_teardown
}

# answer TEXT: what git ls-remote prints, byte for byte.
answer() {
  printf '%s' "$1" >"$NG_ANSWER"
}

# ng ARGS...: run the script. Sets $status, $output and $stderr. Fails first if
# the script is missing, so that "must fail" cases cannot pass for that reason.
ng() {
  [[ -f "$SCRIPT" ]] || {
    echo "scripts/newest-guix.sh does not exist" >&2
    return 1
  }
  run --separate-stderr "$REAL_TIMEOUT" -k 2 30 bash "$SCRIPT" "$@" </dev/null
}

calls() { find "$1" -name '*.argv' | wc -l; }

forget_guix_calls() { rm -f "${NG_GUIX_CALLS:?}"/*; }

# argv_of FILE: the recorded arguments, into the array ARGV.
argv_of() {
  ARGV=()
  mapfile -d '' -t ARGV <"$1"
}

# network_git_calls: number of recorded git calls that would use the network.
network_git_calls() {
  local f a n=0
  for f in "$NG_GIT_CALLS"/*.argv; do
    [[ -e "$f" ]] || continue
    argv_of "$f"
    for a in "${ARGV[@]}"; do
      case $a in
        ls-remote | fetch | clone | pull)
          n=$((n + 1))
          break
          ;;
      esac
    done
  done
  echo "$n"
}

# assert_no_network: no git network command, no curl or wget, and no guix
# command that fetches channels.
assert_no_network() {
  [[ "$(network_git_calls)" -eq 0 ]]
  [[ ! -e "$TEST_ROOT/net-used" ]]
  local f a
  for f in "$NG_GUIX_CALLS"/*.argv; do
    [[ -e "$f" ]] || continue
    argv_of "$f"
    for a in "${ARGV[@]}"; do
      [[ "$a" != time-machine && "$a" != pull ]]
    done
  done
}

# assert_result COMMIT: success, COMMIT on stdout and in OUT/commit, and the
# other two files present.
assert_result() {
  echo "status=$status stdout=$output stderr=$stderr"
  [[ "$status" -eq 0 ]]
  [[ "$output" == "$1" ]]
  [[ "$(<"$OUT/commit")" == "$1" ]]
  [[ "$(wc -c <"$OUT/commit")" -le 41 ]]
  [[ -f "$OUT/channels.scm" ]]
  [[ -f "$OUT/bin/guix" && -x "$OUT/bin/guix" ]]
}

# assert_failed STATUS: that exit status, a message, no stdout, no OUT_DIR and
# no temporary file left.
assert_failed() {
  echo "status=$status stdout=$output stderr=$stderr"
  [[ "$status" -eq "$1" ]]
  [[ -n "$stderr" ]]
  [[ -z "$output" ]]
  [[ ! -e "$OUT" ]]
  [[ -z "$(ls -A "$TMPDIR")" ]]
}

# ---------------------------------------------------------------- resolving

@test "CI-T410 without a commit the lock's master branch is asked for exactly once" {
  ng "$OUT"
  assert_result "$NEW"
  [[ "$(calls "$NG_GIT_CALLS")" -eq 1 ]]
  argv_of "$NG_GIT_CALLS/0.argv"
  local a seen=0 operands=()
  for a in "${ARGV[@]}"; do
    if ((seen)); then
      [[ "$a" == -* ]] || operands+=("$a")
    elif [[ "$a" == ls-remote ]]; then
      seen=1
    fi
  done
  ((seen))
  [[ "${#operands[@]}" -eq 2 ]]
  [[ "${operands[0]}" == "$URL" ]]
  [[ "${operands[1]}" == refs/heads/master ]]
}

@test "CI-T410 the request to the Guix server runs under a time limit" {
  ng "$OUT"
  assert_result "$NEW"
  local limit seconds
  limit=$(<"$NG_GIT_CALLS/0.limit")
  echo "limit='$limit'"
  [[ "$limit" =~ ^([0-9]+)([smhd]?)$ ]]
  seconds=$((10#${BASH_REMATCH[1]}))
  case ${BASH_REMATCH[2]} in
    m) seconds=$((seconds * 60)) ;;
    h) seconds=$((seconds * 3600)) ;;
    d) seconds=$((seconds * 86400)) ;;
  esac
  # 0 would mean no limit; more than ten minutes would not bound anything.
  ((seconds > 0 && seconds <= 600))
}

@test "CI-T410 a warning from git on stderr does not disturb the answer" {
  export NG_GIT_STDERR="warning: redirecting to https://mirror.fixture.invalid/guix.git/"
  ng "$OUT"
  assert_result "$NEW"
}

# ---------------------------------------------------------------- channels.scm

@test "CI-T411 channels.scm is the repository's lock with only the commit replaced, introduction kept" {
  unset NEWEST_GUIX_LOCK
  local lock="$WREPO/ci/channels.lock" old before
  old=$(sed -nE 's/.*\(commit "([0-9a-f]{40})"\).*/\1/p' "$lock")
  [[ "$old" =~ ^[0-9a-f]{40}$ && "$old" != "$NEW" ]]
  before=$(sha256sum <"$lock")
  ng "$OUT"
  assert_result "$NEW"
  diff <(sed "s/(commit \"$old\")/(commit \"$NEW\")/" "$lock") "$OUT/channels.scm"
  command grep -qF 'make-channel-introduction' "$OUT/channels.scm"
  command grep -qF '"9edb3f66fd807b096b48283debdcddccfea34bad"' "$OUT/channels.scm"
  command grep -qF '"BBB0 2DDF 2CEA F6A8 0D1D  E643 A2A0 6DF2 A33A 54FA"' "$OUT/channels.scm"
  [[ "$(sha256sum <"$lock")" == "$before" ]]
}

@test "CI-T411 NEWEST_GUIX_LOCK names the lock that is copied, for a given commit too" {
  ng "$OUT" "$NEW"
  assert_result "$NEW"
  diff <(sed "s/$OLD/$NEW/" "$FX/channels.lock") "$OUT/channels.scm"
}

# ---------------------------------------------------------------- given commit

@test "CI-T412 a given commit is used without any network access" {
  export NG_GIT_EXIT=128
  ng "$OUT" "$NEW"
  assert_result "$NEW"
  assert_no_network
}

@test "CI-T412 anything but 40 lowercase hex digits as commit exits 2 and writes nothing" {
  local bad=(
    ''
    master
    "${NEW:0:39}"
    "${NEW}0"
    "${NEW^^}"
    "${NEW:0:39}g"
    " $NEW"
    "$NEW "
    "$NEW"$'\n'
    "$NEW"$'\n'"$OLD"
    "$NEW"$'\n'"(system \"touch pwned\")"
    "${NEW:0:39}\""
    "$NEW\") (system \"touch pwned"
    '$(touch pwned)'
    "$NEW\$(touch pwned)"
    "$NEW\`touch pwned\`"
  )
  local commit
  for commit in "${bad[@]}"; do
    printf 'commit: %q\n' "$commit"
    ng "$OUT" "$commit"
    assert_failed 2
    assert_no_network
    [[ -z "$(ls -A "$TEST_ROOT/cwd")" ]]
  done
}

# ---------------------------------------------------------------- answers

@test "CI-T413 an answer that is not one well-formed master line fails and leaves nothing" {
  local tab=$'\t' nl=$'\n' master=refs/heads/master
  local bad=(
    ''
    "$nl"
    "not a ref list$nl"
    "$NEW$nl"
    "$master$nl"
    "${NEW:0:39}$tab$master$nl"
    "${NEW}0$tab$master$nl"
    "${NEW^^}$tab$master$nl"
    "${NEW:0:39}g$tab$master$nl"
    "ref: $NEW$tab$master$nl"
    "$NEW$tab$master${tab}extra$nl"
    "$NEW$tab$master"$'\r'"$nl"
    "$NEW\") (system \"touch pwned$tab$master$nl"
    "\$(touch pwned)$tab$master$nl"
    "$NEW${tab}HEAD$nl"
    "$NEW${tab}refs/heads/main$nl"
    "$NEW${tab}refs/heads/master-next$nl"
    "$NEW${tab}refs/tags/master$nl"
    # ls-remote patterns match the tail of a ref name.
    "$NEW${tab}refs/remotes/origin/refs/heads/master$nl"
    "$NEW$tab$master$nl$OLD$tab$master$nl"
    "$NEW$tab$master$nl$NEW$tab$master$nl"
    "$NEW$tab$master$nl$OLD${tab}refs/heads/other$nl"
    "$OLD${tab}refs/heads/other$nl$NEW$tab$master$nl"
    "$NEW$tab$master${nl}trailing garbage$nl"
    "warning: something$nl$NEW$tab$master$nl"
  )
  local text
  for text in "${bad[@]}"; do
    printf 'answer: %q\n' "$text"
    answer "$text"
    ng "$OUT"
    assert_failed 1
    [[ -z "$(ls -A "$TEST_ROOT/cwd")" ]]
  done
}

@test "CI-T413 a rejected answer leaves an existing empty OUT_DIR empty" {
  answer ''
  mkdir "$OUT"
  ng "$OUT"
  echo "status=$status stderr=$stderr"
  [[ "$status" -eq 1 ]]
  [[ ! -e "$OUT" || (-d "$OUT" && -z "$(ls -A "$OUT")") ]]
}

# ---------------------------------------------------------------- unreachable

@test "CI-T414 an unreachable Guix server exits 1 naming the URL, even if git printed an answer" {
  local code text
  export NG_GIT_STDERR="fatal: unable to access the remote"
  for code in 1 2 128; do
    export NG_GIT_EXIT=$code
    for text in '' "$NEW"$'\trefs/heads/master\n'; do
      answer "$text"
      ng "$OUT"
      assert_failed 1
      [[ "$stderr" == *"$URL"* ]]
    done
  done
}

@test "CI-T414 a Guix server that does not answer in time exits 1 naming the URL" {
  export NG_GIT_HANG=1
  local text
  for text in '' "$NEW"$'\trefs/heads/master\n'; do
    answer "$text"
    ng "$OUT"
    assert_failed 1
    [[ "$stderr" == *"$URL"* ]]
  done
}

# ---------------------------------------------------------------- wrapper

# wrapped CWD ARGS...: run "guix ARGS" as a later step would, with OUT/bin first
# on PATH and another guix right behind it that must not be run.
wrapped() {
  local dir=$1
  shift
  mkdir -p "$TEST_ROOT/decoy"
  printf '#!/usr/bin/env bash\ntouch %q\nexit 96\n' "$TEST_ROOT/decoy-used" >"$TEST_ROOT/decoy/guix"
  chmod 755 "$TEST_ROOT/decoy/guix"
  cd "$dir" || return 1
  run --separate-stderr env PATH="$OUT/bin:$TEST_ROOT/decoy:$PATH" \
    "$REAL_TIMEOUT" -k 2 20 guix "$@" <<<"text on stdin"
}

# assert_time_machine ARGS...: the only call of the original guix was
# "time-machine -C OUT/channels.scm -- ARGS", with no other option.
assert_time_machine() {
  echo "status=$status stderr=$stderr"
  [[ "$(calls "$NG_GUIX_CALLS")" -eq 1 ]]
  [[ ! -e "$TEST_ROOT/decoy-used" ]]
  argv_of "$NG_GUIX_CALLS/0.argv"
  printf 'argv: %q\n' "${ARGV[@]}"
  [[ "${ARGV[0]}" == time-machine ]]
  local channels rest
  case ${ARGV[1]} in
    -C | --channels)
      channels=${ARGV[2]}
      rest=("${ARGV[@]:3}")
      ;;
    --channels=*)
      channels=${ARGV[1]#--channels=}
      rest=("${ARGV[@]:2}")
      ;;
    *) return 1 ;;
  esac
  [[ "$channels" == /* && "$channels" -ef "$OUT/channels.scm" ]]
  [[ "${rest[0]}" == -- ]]
  rest=("${rest[@]:1}")
  [[ "${#rest[@]}" -eq "$#" ]]
  local i=0 want
  for want in "$@"; do
    [[ "${rest[i]}" == "$want" ]]
    i=$((i + 1))
  done
}

@test "CI-T415 the wrapper runs the original guix time-machine with the arguments intact and authentication on" {
  ng "$OUT"
  assert_result "$NEW"
  forget_guix_calls
  mkdir "$TEST_ROOT/elsewhere"
  : >"$TEST_ROOT/elsewhere/a-file"
  local args=(build -L "/a dir/channel" "" "  padded  " "it's" 'say "hi"' '*'
    '$(touch pwned)' '`touch pwned`' '$HOME' 'back\slash\n' $'two\nlines' -- -C --channels=x)
  wrapped "$TEST_ROOT/elsewhere" "${args[@]}"
  [[ "$status" -eq 0 ]]
  assert_time_machine "${args[@]}"
  [[ ! -e "$TEST_ROOT/elsewhere/pwned" ]]
}

@test "CI-T415 the wrapper keeps the working directory, stdin, stdout and stderr" {
  ng "$OUT"
  assert_result "$NEW"
  forget_guix_calls
  mkdir "$TEST_ROOT/elsewhere"
  wrapped "$TEST_ROOT/elsewhere" repl
  [[ "$status" -eq 0 ]]
  assert_time_machine repl
  [[ "$(<"$NG_GUIX_CALLS/0.pwd")" -ef "$TEST_ROOT/elsewhere" ]]
  [[ "$(<"$NG_GUIX_CALLS/0.stdin")" == "text on stdin" ]]
  [[ "$output" == "guix fixture stdout" ]]
  [[ "$stderr" == "guix fixture stderr" ]]
}

@test "CI-T415 the wrapper exits with the status of guix" {
  ng "$OUT"
  assert_result "$NEW"
  local code
  for code in 0 1 2 57; do
    forget_guix_calls
    export NG_GUIX_EXIT=$code
    wrapped "$TEST_ROOT/cwd" describe -f json
    [[ "$status" -eq "$code" ]]
    assert_time_machine describe -f json
  done
}

@test "CI-T415 the wrapper of a relative OUT_DIR works from another directory, also without arguments" {
  ng out "$NEW"
  OUT="$TEST_ROOT/cwd/out"
  assert_result "$NEW"
  forget_guix_calls
  mkdir "$TEST_ROOT/elsewhere"
  wrapped "$TEST_ROOT/elsewhere"
  [[ "$status" -eq 0 ]]
  assert_time_machine
}

# ---------------------------------------------------------------- bad inputs

@test "CI-T416 a lock that is missing or does not pin exactly one commit exits 1" {
  local lock commit
  for lock in "$TEST_ROOT/no-such.lock" "$FX/no-commit.lock" "$FX/two-commits.lock" \
    "$FX/two-commits-one-line.lock"; do
    export NEWEST_GUIX_LOCK=$lock
    for commit in '' "$NEW"; do
      echo "lock=$lock commit=$commit"
      ng "$OUT" ${commit:+"$commit"}
      assert_failed 1
    done
  done
}

@test "CI-T417 an OUT_DIR that is not an empty directory is refused and left unchanged" {
  local kind before
  for kind in file-inside hidden-file earlier-result regular-file; do
    echo "kind=$kind"
    rm -rf "${OUT:?}"
    case $kind in
      file-inside) mkdir "$OUT" && echo keep >"$OUT/notes" ;;
      hidden-file) mkdir "$OUT" && echo keep >"$OUT/.hidden" ;;
      earlier-result)
        mkdir -p "$OUT/bin"
        echo "$OLD" >"$OUT/commit"
        echo keep >"$OUT/channels.scm"
        echo keep >"$OUT/bin/guix"
        ;;
      regular-file) echo keep >"$OUT" ;;
    esac
    if [[ -d "$OUT" ]]; then
      before=$(tree_checksum "$OUT")
    else
      before=$(sha256sum <"$OUT")
    fi
    ng "$OUT" "$NEW"
    echo "status=$status stderr=$stderr"
    [[ "$status" -eq 1 || "$status" -eq 2 ]]
    [[ -n "$stderr" && -z "$output" ]]
    if [[ -d "$OUT" ]]; then
      [[ "$(tree_checksum "$OUT")" == "$before" ]]
    else
      [[ -f "$OUT" && "$(sha256sum <"$OUT")" == "$before" ]]
    fi
  done
}

@test "CI-T417 an existing empty OUT_DIR is filled" {
  mkdir "$OUT"
  ng "$OUT" "$NEW"
  assert_result "$NEW"
}

# ------------------------------------------------- the CI image's partial clone
# Guix keeps its channel checkouts in ~/.cache/guix/checkouts-v2. The one in the
# CI image is a partial clone, which Guix cannot complete itself, so the script
# fetches the commit with git before Guix needs it. These tests use real
# repositories on file://; only git's failures are stubbed.

g() {
  "$REAL_GIT" -c user.name=fixture -c user.email=fixture@example.invalid \
    -c commit.gpgsign=false -c core.hooksPath=/dev/null -c init.defaultBranch=master "$@"
}

# commit_server TEXT [FILE...]: write TEXT into the files (default: a) of the
# server's work tree and publish the commit on the branch checked out there.
commit_server() {
  local text=$1 f
  shift
  (($# > 0)) || set -- a
  for f in "$@"; do
    mkdir -p "$(dirname "$SEED/$f")"
    echo "$text $f" >"$SEED/$f"
  done
  g -C "$SEED" add -A
  g -C "$SEED" commit -q -m "$text"
  g -C "$SEED" push -q "$SERVER" HEAD
}

tip() { g -C "$SEED" rev-parse HEAD; }

# server_setup: a server with one commit (FIRST), a lock naming its URL, and
# every git call of the script run by the real git.
server_setup() {
  SERVER="$TEST_ROOT/server.git"
  SEED="$TEST_ROOT/seed"
  SERVER_URL="file://$SERVER"
  g init -q --bare "$SERVER"
  g -C "$SERVER" config uploadpack.allowFilter true
  g -C "$SERVER" config uploadpack.allowAnySHA1InWant true
  g init -q "$SEED"
  commit_server first a b
  FIRST=$(tip)
  sed "s|$URL|$SERVER_URL|; s|$OLD|$FIRST|" "$FX/channels.lock" >"$TEST_ROOT/channels.lock"
  export NEWEST_GUIX_LOCK="$TEST_ROOT/channels.lock"
}

# new_commits: two more commits on master. The middle one's version of "a"
# (MIDDLE_BLOB) is replaced again by TARGET: only a fetch without filter brings it.
new_commits() {
  commit_server middle a
  MIDDLE_BLOB=$(g -C "$SEED" rev-parse HEAD:a)
  commit_server target a new/file
  TARGET=$(tip)
}

# clone_at DIR [URL [partial|complete]]: a checkout as Guix keeps them.
clone_at() {
  local url=${2:-$SERVER_URL} filter=(--filter=blob:none)
  [[ "${3:-partial}" == partial ]] || filter=()
  mkdir -p "${1%/*}"
  g clone -q "${filter[@]}" "$url" "$1"
  if [[ "${3:-partial}" == partial ]]; then
    [[ "$(g -C "$1" config remote.origin.promisor)" == true ]]
  fi
}

checkouts() { echo "$HOME/.cache/guix/checkouts-v2"; }

# git_calls SUB: how often the script ran that subcommand.
git_calls() {
  local f n=0
  for f in "$NG_GIT_CALLS"/*.sub; do
    [[ -e "$f" && "$(<"$f")" == "$1" ]] && n=$((n + 1))
  done
  echo "$n"
}

# run_ng ARGS...: run the script with the real git behind the recording one.
run_ng() {
  NG_REAL_GIT=$REAL_GIT ng "$@"
}

has_object() { GIT_NO_LAZY_FETCH=1 g -C "$1" cat-file -e "$2" 2>/dev/null; }

# assert_completed DIR: the checkout is at TARGET with all of its files, and has
# what only an unfiltered fetch of that commit brings.
assert_completed() {
  [[ "$(g -C "$1" rev-parse HEAD)" == "$TARGET" ]] ||
    { echo "$1 is at $(g -C "$1" rev-parse HEAD), not $TARGET" >&2; return 1; }
  [[ -z "$(g -C "$1" status --porcelain)" ]]
  [[ "$(<"$1/a")" == "target a" && "$(<"$1/new/file")" == "target new/file" ]]
  [[ -z "$(GIT_NO_LAZY_FETCH=1 g -C "$1" rev-list --objects --no-walk --missing=print "$TARGET" |
    command grep '^?' || true)" ]]
  has_object "$1" "$MIDDLE_BLOB" || { echo "the fetch was filtered" >&2; return 1; }
}

@test "CI-T417b the partial clone of the channel gets the resolved or given commit, unfiltered, and is moved to it" {
  local mode dir args
  server_setup
  dir="$(checkouts)/abc"
  for mode in resolved given; do
    echo "commit $mode"
    rm -rf "${SERVER:?}" "${SEED:?}" "${dir:?}" "${OUT:?}"
    rm -f "${NG_GIT_CALLS:?}"/*
    server_setup
    clone_at "$dir"
    new_commits
    args=("$OUT")
    [[ "$mode" == resolved ]] || args+=("$TARGET")
    run_ng "${args[@]}"
    assert_result "$TARGET"
    assert_completed "$dir"
    [[ "$(git_calls fetch)" -eq 1 ]]
    [[ "$(git_calls ls-remote)" -eq "$([[ "$mode" == resolved ]] && echo 1 || echo 0)" ]]
  done
}

@test "CI-T417b only the named commit is fetched, not what the server has besides it" {
  local dir later side
  server_setup
  dir="$(checkouts)/abc"
  clone_at "$dir"
  new_commits
  commit_server later c
  later=$(tip)
  g -C "$SEED" checkout -q -b side "$FIRST"
  commit_server side d
  side=$(tip)
  run_ng "$OUT" "$TARGET"
  assert_result "$TARGET"
  assert_completed "$dir"
  run ! has_object "$dir" "$later"
  run ! has_object "$dir" "$side"
}

@test "CI-T417b both time limits of fetch and reset are at most five minutes" {
  local f sub n seconds
  server_setup
  clone_at "$(checkouts)/abc"
  new_commits
  run_ng "$OUT"
  assert_result "$TARGET"
  for f in "$NG_GIT_CALLS"/*.sub; do
    sub=$(<"$f")
    [[ "$sub" == fetch || "$sub" == reset ]] || continue
    n=$(<"${f%.sub}.limit")
    echo "$sub: limit '$n'"
    [[ "$n" =~ ^([0-9]+)([sm]?)$ ]]
    seconds=$((10#${BASH_REMATCH[1]}))
    [[ "${BASH_REMATCH[2]}" != m ]] || seconds=$((seconds * 60))
    ((seconds > 0 && seconds <= 300))
  done
  [[ "$(git_calls fetch)" -eq 1 && "$(git_calls reset)" -eq 1 ]]
}

@test "CI-T417b the checkout is looked for under XDG_CACHE_HOME when that is set" {
  local mine other before
  server_setup
  export XDG_CACHE_HOME="$TEST_ROOT/xdg"
  mine="$XDG_CACHE_HOME/guix/checkouts-v2/abc"
  other="$(checkouts)/abc"
  clone_at "$mine"
  clone_at "$other"
  new_commits
  before=$(tree_checksum "$other")
  run_ng "$OUT"
  assert_result "$TARGET"
  assert_completed "$mine"
  [[ "$(tree_checksum "$other")" == "$before" ]]
}

@test "CI-T417b among several checkouts only the partial clone of the lock's URL is changed" {
  local d others=() before=() i
  server_setup
  d=$(checkouts)
  g clone -q --bare "$SERVER" "$TEST_ROOT/server.git-mirror"
  g -C "$TEST_ROOT/server.git-mirror" config uploadpack.allowFilter true
  clone_at "$d/aaa-complete" "$SERVER_URL" complete
  clone_at "$d/bbb-other-url" "$SERVER_URL-mirror"
  clone_at "$d/mmm-the-one"
  mkdir -p "$d/ccc-not-a-repository"
  others=("$d/aaa-complete" "$d/bbb-other-url" "$d/ccc-not-a-repository")
  new_commits
  for i in "${others[@]}"; do before+=("$(tree_checksum "$i")"); done
  run_ng "$OUT"
  assert_result "$TARGET"
  assert_completed "$d/mmm-the-one"
  for i in "${!others[@]}"; do
    [[ "$(tree_checksum "${others[i]}")" == "${before[i]}" ]] ||
      { echo "changed: ${others[i]}" >&2; return 1; }
  done
}

@test "CI-T417b without a partial clone of that URL nothing is fetched or changed" {
  local state d before
  server_setup
  d=$(checkouts)
  g clone -q --bare "$SERVER" "$TEST_ROOT/server.git-mirror"
  g -C "$TEST_ROOT/server.git-mirror" config uploadpack.allowFilter true
  for state in no-cache empty complete other-url; do
    echo "$state"
    rm -rf "${HOME:?}/.cache" "${OUT:?}"
    rm -f "${NG_GIT_CALLS:?}"/*
    case $state in
      empty) mkdir -p "$d" ;;
      complete) clone_at "$d/abc" "$SERVER_URL" complete ;;
      other-url) clone_at "$d/abc" "$SERVER_URL-mirror" ;;
    esac
    before=''
    [[ ! -d "$HOME/.cache" ]] || before=$(tree_checksum "$HOME/.cache")
    run_ng "$OUT"
    assert_result "$(tip)"
    [[ "$(git_calls fetch)$(git_calls reset)$(git_calls clone)$(git_calls pull)" == 0000 ]]
    if [[ -n "$before" ]]; then
      [[ "$(tree_checksum "$HOME/.cache")" == "$before" ]]
    else
      [[ ! -e "$HOME/.cache/guix" ]]
    fi
  done
}

# pauses N: N pauses were made, none of them zero.
pauses() {
  [[ "$(wc -l <"$NG_SLEEPS")" -eq "$1" ]] ||
    { echo "pauses: $(cat "$NG_SLEEPS")" >&2; return 1; }
  ! command grep -qE '^0*(\.0*)?[smhd]?$' "$NG_SLEEPS"
}

# retries_setup: a partial clone behind the server, and no record yet.
retries_setup() {
  server_setup
  clone_at "$(checkouts)/abc"
  new_commits
}

@test "CI-T417b ls-remote, fetch and reset each succeed at the third attempt, with a pause between attempts" {
  local sub
  retries_setup
  for sub in ls-remote fetch reset; do
    echo "$sub fails twice"
    g -C "$(checkouts)/abc" reset -q --hard "$FIRST"
    rm -rf "${OUT:?}"
    rm -f "${NG_GIT_CALLS:?}"/*
    : >"$NG_SLEEPS"
    export NG_FAIL="$sub:2"
    run_ng "$OUT"
    assert_result "$TARGET"
    [[ "$(git_calls "$sub")" -eq 3 ]]
    pauses 2
    [[ "$(g -C "$(checkouts)/abc" rev-parse HEAD)" == "$TARGET" ]]
  done
}

@test "CI-T417b after a third failure of ls-remote, fetch or reset it exits 1 and leaves no OUT_DIR" {
  local sub
  retries_setup
  for sub in ls-remote fetch reset; do
    echo "$sub always fails"
    g -C "$(checkouts)/abc" reset -q --hard "$FIRST"
    rm -f "${NG_GIT_CALLS:?}"/*
    : >"$NG_SLEEPS"
    export NG_FAIL="$sub:99"
    run_ng "$OUT"
    assert_failed 1
    [[ "$(git_calls "$sub")" -eq 3 ]]
    pauses 2
  done
}

@test "CI-T417b a given commit whose fetch always fails exits 1 and leaves no OUT_DIR" {
  retries_setup
  export NG_FAIL="fetch:99"
  run_ng "$OUT" "$TARGET"
  assert_failed 1
  [[ "$(git_calls fetch)" -eq 3 ]]
}

@test "CI-T417b a fetch or reset that does not end is stopped by its limit, three times, and then it fails" {
  local sub
  retries_setup
  for sub in fetch reset; do
    echo "$sub hangs"
    g -C "$(checkouts)/abc" reset -q --hard "$FIRST"
    rm -f "${NG_GIT_CALLS:?}"/*
    export NG_HANG_SUB=$sub
    run_ng "$OUT"
    assert_failed 1
    [[ "$(git_calls "$sub")" -eq 3 ]]
  done
}

@test "CI-T417b a usage error makes no attempt and touches no checkout" {
  local dir before
  retries_setup
  dir="$(checkouts)/abc"
  before=$(tree_checksum "$dir")
  run_ng "$OUT" "${TARGET:0:39}"
  assert_failed 2
  run_ng "$OUT" "$TARGET" extra
  assert_failed 2
  [[ "$(calls "$NG_GIT_CALLS")" -eq 0 ]]
  [[ ! -s "$NG_SLEEPS" ]]
  [[ "$(tree_checksum "$dir")" == "$before" ]]
}
