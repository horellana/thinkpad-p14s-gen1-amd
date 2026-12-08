#!/usr/bin/env bats
# scripts/authenticate-channel.sh [DIR]: reads the channel introduction from
# DIR/README.md and runs `guix git authenticate` on DIR up to its HEAD. Here
# `guix` is a local stand-in that dumps its argv, one argument per line between
# angle brackets, so argument boundaries are visible. Real authentication is
# covered by tests/integration/channel-auth.bats.

SCRIPT="$BATS_TEST_DIRNAME/../../scripts/authenticate-channel.sh"
GOOD_COMMIT=9c49ca2256e0bed8841ff0986bffc6c119c2dd3c
GOOD_FPR="8D21 3830 A8C5 37BD 9C68  3D31 DDD6 A68B 1976 7006"

setup() {
  load ../helpers/common
  common_setup
  FIXREPO="$TEST_ROOT/repo"
  BIN="$TEST_ROOT/bin"
  GUIX_ARGV="$TEST_ROOT/guix-argv.log"
  mkdir -p "$BIN"
  cat >"$BIN/guix" <<'STUB'
#!/bin/sh
{
  echo "CALL"
  for a in "$@"; do printf 'ARG<%s>\n' "$a"; done
} >>"$GUIX_ARGV_LOG"
exit 0
STUB
  chmod +x "$BIN/guix"
  export GUIX_ARGV_LOG="$GUIX_ARGV"
  export PATH="$BIN:$PATH"
  : >"$GUIX_ARGV"
}

teardown() {
  common_teardown
}

# make_repo COMMIT FPR_LINE: fixture git repo whose README.md carries the
# snippet with the given commit string and fingerprint text (FPR_LINE is the
# whole fingerprint form, or empty for no fingerprint at all).
make_repo() {
  local commit=$1 fpr=$2
  mkdir -p "$FIXREPO"
  git -C "$FIXREPO" init -q
  {
    echo '# Fixture'
    echo
    echo '```scheme'
    echo '(channel'
    echo "  (name 'fixture)"
    echo '  (introduction'
    echo '   (make-channel-introduction'
    echo "    \"$commit\""
    [[ -n "$fpr" ]] && echo "    $fpr))))" || echo '    ))))'
    echo '```'
  } >"$FIXREPO/README.md"
  git -C "$FIXREPO" add README.md
  git -C "$FIXREPO" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false \
    commit -q -m fixture
}

@test "CI-T17 guix git authenticate gets the README commit, the fingerprint as one argument and --end=HEAD" {
  make_repo "$GOOD_COMMIT" "(openpgp-fingerprint
     \"$GOOD_FPR\")"
  local head
  head=$(git -C "$FIXREPO" rev-parse HEAD)
  run bash "$SCRIPT" "$FIXREPO"
  [ "$status" -eq 0 ]
  [ "$(command grep -c '^CALL$' "$GUIX_ARGV")" -eq 1 ]
  command grep -qx 'ARG<git>' "$GUIX_ARGV"
  command grep -qx 'ARG<authenticate>' "$GUIX_ARGV"
  command grep -qx "ARG<$GOOD_COMMIT>" "$GUIX_ARGV"
  command grep -qx "ARG<--end=$head>" "$GUIX_ARGV"
  # The fingerprint is a single argument with its spaces; no argument is a
  # fragment of it.
  local fprline
  fprline=$(command grep -E '^ARG<8D21' "$GUIX_ARGV")
  [ "$(printf '%s\n' "$fprline" | wc -l)" -eq 1 ]
  [[ "$fprline" == *" "* ]]
  [ "$(printf '%s' "$fprline" | sed 's/^ARG<//; s/>$//' | tr -d ' ')" = "$(tr -d ' ' <<<"$GOOD_FPR")" ]
  ! command grep -qx 'ARG<8D21>' "$GUIX_ARGV"
}

@test "CI-T18 a README without make-channel-introduction fails naming README.md and does not call guix" {
  mkdir -p "$FIXREPO"
  git -C "$FIXREPO" init -q
  printf '# Fixture\n\nNo introduction here.\n' >"$FIXREPO/README.md"
  git -C "$FIXREPO" add README.md
  git -C "$FIXREPO" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false \
    commit -q -m fixture
  run bash "$SCRIPT" "$FIXREPO"
  [ "$status" -ne 0 ]
  [[ "$output" == *"README.md"* ]]
  [ ! -s "$GUIX_ARGV" ]
}

@test "CI-T19 a commit that is not 40 hex digits fails and does not call guix" {
  make_repo "9c49ca2256e0bed8841ff0986bffc6c119c2dd3" "(openpgp-fingerprint
     \"$GOOD_FPR\")"
  [ -f "$SCRIPT" ]
  run bash "$SCRIPT" "$FIXREPO"
  [ "$status" -ne 0 ]
  [ "$status" -ne 127 ]
  [ -n "$output" ]
  [ ! -s "$GUIX_ARGV" ]
}

@test "CI-T19 a non-hex commit fails and does not call guix" {
  make_repo "zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz" "(openpgp-fingerprint
     \"$GOOD_FPR\")"
  [ -f "$SCRIPT" ]
  run bash "$SCRIPT" "$FIXREPO"
  [ "$status" -ne 0 ]
  [ "$status" -ne 127 ]
  [ -n "$output" ]
  [ ! -s "$GUIX_ARGV" ]
}

@test "CI-T19 an introduction without a fingerprint fails and does not call guix" {
  make_repo "$GOOD_COMMIT" ""
  [ -f "$SCRIPT" ]
  run bash "$SCRIPT" "$FIXREPO"
  [ "$status" -ne 0 ]
  [ "$status" -ne 127 ]
  [ -n "$output" ]
  [ ! -s "$GUIX_ARGV" ]
}
