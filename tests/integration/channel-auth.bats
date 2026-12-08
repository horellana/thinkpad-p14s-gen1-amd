#!/usr/bin/env bats
# Channel authentication, checked with `guix git authenticate` on temporary
# clones. The repository's own refs are never modified: every commit made here
# lands in a clone under the test's private TMPDIR.

INTRO_COMMIT=9c49ca2256e0bed8841ff0986bffc6c119c2dd3c
INTRO_FPR="8D21 3830 A8C5 37BD 9C68  3D31 DDD6 A68B 1976 7006"

setup_file() {
  load ../helpers/common
  export OTHER_KEY_HOME="$BATS_FILE_TMPDIR/other-key"
  make_test_key "$OTHER_KEY_HOME" "unauthorized <unauthorized@example.invalid>"
}

teardown_file() {
  GNUPGHOME="$OTHER_KEY_HOME" gpgconf --kill all >/dev/null 2>&1 || true
}

setup() {
  load ../helpers/common
  common_setup
  CLONE="$TEST_ROOT/clone"
}

teardown() {
  common_teardown
}

# make_clone: clone of this repository (shared refs, so the keyring branch is
# there) checked out at the signed introduction commit on a temporary branch.
make_clone() {
  git clone -q "$REPO_ROOT" "$CLONE"
  git -C "$CLONE" branch keyring origin/keyring
  git -C "$CLONE" checkout -q -B work "$INTRO_COMMIT"
}

# authenticate_head COMMIT FINGERPRINT: authenticate the clone up to its HEAD.
authenticate_head() {
  local end
  end=$(git -C "$CLONE" rev-parse HEAD)
  guix git authenticate -r "$CLONE" --end="$end" "$1" "$2"
}

@test "CI-T20 the script authenticates a clone with the introduction published in README.md" {
  [ -f "$REPO_ROOT/README.md" ] || skip "README.md is absent: the make-channel-introduction snippet has not been written yet"
  local snippet fpr
  snippet=$(command grep -A8 'make-channel-introduction' "$REPO_ROOT/README.md")
  [ -n "$snippet" ]
  fpr=$(printf '%s\n' "$snippet" | tr '\n' ' ' | sed -n 's/.*openpgp-fingerprint[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1)
  [ -n "$fpr" ]
  # The fingerprint must be one the repository itself authorizes.
  squash() { tr -d ' \n' <<<"$1"; }
  [[ "$(tr -d ' \n' <"$REPO_ROOT/.guix-authorizations")" == *"$(squash "$fpr")"* ]]
  git clone -q "$REPO_ROOT" "$CLONE"
  git -C "$CLONE" branch keyring origin/keyring
  run bash "$REPO_ROOT/scripts/authenticate-channel.sh" "$CLONE"
  [ "$status" -eq 0 ]
}

@test "authentication succeeds up to the signed introduction commit" {
  make_clone
  run authenticate_head "$INTRO_COMMIT" "$INTRO_FPR"
  [ "$status" -eq 0 ]
}

@test "an unsigned commit on top of the introduction fails authentication" {
  make_clone
  run authenticate_head "$INTRO_COMMIT" "$INTRO_FPR"
  [ "$status" -eq 0 ]
  git -C "$CLONE" -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false \
    commit -q --allow-empty -m "unsigned change"
  run authenticate_head "$INTRO_COMMIT" "$INTRO_FPR"
  [ "$status" -ne 0 ]
  [[ "$output" == *"signature"* ]]
}

@test "a commit signed by a key that is not authorized fails authentication" {
  make_clone
  run authenticate_head "$INTRO_COMMIT" "$INTRO_FPR"
  [ "$status" -eq 0 ]
  local keyid
  keyid=$(GNUPGHOME="$OTHER_KEY_HOME" gpg --batch --list-keys --with-colons |
    awk -F: '/^fpr/ {print $10; exit}')
  [ -n "$keyid" ]
  GNUPGHOME="$OTHER_KEY_HOME" git -C "$CLONE" -c user.name=test -c user.email=test@example.invalid \
    -c user.signingkey="$keyid" -c gpg.program=gpg \
    commit -q -S --allow-empty -m "signed by a stranger"
  # The commit really carries a signature, so the failure is about authorization.
  [ "$(GNUPGHOME="$OTHER_KEY_HOME" git -C "$CLONE" log -1 --format=%G?)" != N ]
  run authenticate_head "$INTRO_COMMIT" "$INTRO_FPR"
  [ "$status" -ne 0 ]
}

# make_script_clone: clone at the signed introduction commit with the README
# snippet in the working tree (untracked, so history stays the signed one) and
# the local keyring branch.
make_script_clone() {
  make_clone
  cat >"$CLONE/README.md" <<README
(make-channel-introduction
  "$INTRO_COMMIT"
  (openpgp-fingerprint
   "$INTRO_FPR"))
README
}

@test "CI-T21 the script fails on an unsigned commit at HEAD and mentions the signature" {
  make_script_clone
  run bash "$REPO_ROOT/scripts/authenticate-channel.sh" "$CLONE"
  [ "$status" -eq 0 ]
  git -C "$CLONE" -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false \
    commit -q --allow-empty -m "unsigned change"
  run bash "$REPO_ROOT/scripts/authenticate-channel.sh" "$CLONE"
  [ "$status" -ne 0 ]
  [[ "$output" == *"signature"* ]]
}

@test "CI-T22 the script fails on a commit signed by an unauthorized key" {
  make_script_clone
  run bash "$REPO_ROOT/scripts/authenticate-channel.sh" "$CLONE"
  [ "$status" -eq 0 ]
  local keyid
  keyid=$(GNUPGHOME="$OTHER_KEY_HOME" gpg --batch --list-keys --with-colons |
    awk -F: '/^fpr/ {print $10; exit}')
  [ -n "$keyid" ]
  GNUPGHOME="$OTHER_KEY_HOME" git -C "$CLONE" -c user.name=test -c user.email=test@example.invalid \
    -c user.signingkey="$keyid" -c gpg.program=gpg \
    commit -q -S --allow-empty -m "signed by a stranger"
  [ "$(GNUPGHOME="$OTHER_KEY_HOME" git -C "$CLONE" log -1 --format=%G?)" != N ]
  run bash "$REPO_ROOT/scripts/authenticate-channel.sh" "$CLONE"
  [ "$status" -ne 0 ]
}

@test "CI-T23 the script fails naming keyring when the clone has no local keyring branch" {
  git clone -q "$REPO_ROOT" "$CLONE"
  git -C "$CLONE" checkout -q -B work "$INTRO_COMMIT"
  [ -z "$(git -C "$CLONE" branch --list keyring)" ]
  cat >"$CLONE/README.md" <<README
(make-channel-introduction
  "$INTRO_COMMIT"
  (openpgp-fingerprint
   "$INTRO_FPR"))
README
  run bash "$REPO_ROOT/scripts/authenticate-channel.sh" "$CLONE"
  [ "$status" -ne 0 ]
  [[ "$output" == *"keyring"* ]]
}
