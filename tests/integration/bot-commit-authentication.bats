#!/usr/bin/env bats
# A commit made by scripts/commit-kernel-update.sh itself, checked by the real
# `guix git authenticate` on a throwaway channel with throwaway keys and an
# empty authentication cache.

# KP_REPO and KP_SCRATCH are set by the fixture library.
# shellcheck disable=SC2154

setup_file() {
  load ../helpers/common
  local d=${BATS_FILE_TMPDIR:?}
  make_test_key "$d/maintainer" "Fixture Maintainer <m@example.invalid>"
  make_test_key "$d/bot" "Fixture Bot <b@example.invalid>"
  GNUPGHOME="$d/bot" gpg --batch --armor --export-secret-keys >"$d/bot.sec"
}

teardown_file() {
  local home
  for home in maintainer bot; do
    GNUPGHOME="${BATS_FILE_TMPDIR:?}/$home" gpgconf --kill all >/dev/null 2>&1 || true
  done
}

setup() {
  load ../helpers/common
  load ../fixtures/kernel-update/patches/lib
  common_setup
  command -v guix >/dev/null || skip "guix not found"
  M=$(fingerprint "$BATS_FILE_TMPDIR/maintainer")
  B=$(fingerprint "$BATS_FILE_TMPDIR/bot")
}

teardown() {
  common_teardown
}

fingerprint() { # HOME
  GNUPGHOME="$1" gpg --batch --list-keys --with-colons 2>/dev/null |
    awk -F: '/^fpr/ {print $10; exit}'
}

# maintainer ARGS...: a git command in the channel, signing with M.
maintainer() {
  GNUPGHOME="$BATS_FILE_TMPDIR/maintainer" kp_git "$KP_REPO" \
    -c user.signingkey="$M" -c gpg.program=gpg "$@"
}

# authorize FINGERPRINT...: write and stage .guix-authorizations.
authorize() {
  local fpr
  {
    printf '(authorizations (version 0) ('
    for fpr in "$@"; do
      printf '("%s" (name "%s"))' "$fpr" "${fpr:0:8}"
    done
    printf '))\n'
  } >"$KP_REPO/.guix-authorizations"
  kp_git "$KP_REPO" add .guix-authorizations
}

# make_channel: the fixture repository with a keyring branch holding both public
# keys and, on master, the maintainer's signed introduction.
make_channel() {
  local name tree
  kp_make_repo 7.3.11
  GNUPGHOME="$BATS_FILE_TMPDIR/maintainer" gpg --batch --armor --export >"$TEST_ROOT/maintainer.pub"
  GNUPGHOME="$BATS_FILE_TMPDIR/bot" gpg --batch --armor --export >"$TEST_ROOT/bot.pub"
  tree=$(for name in maintainer bot; do
    printf '100644 blob %s\t%s.key\n' \
      "$(kp_git "$KP_REPO" hash-object -w "$TEST_ROOT/$name.pub")" "$name"
  done | kp_git "$KP_REPO" mktree)
  kp_git "$KP_REPO" update-ref refs/heads/keyring \
    "$(kp_git "$KP_REPO" commit-tree -m keyring "$tree")"
  authorize "$M"
  maintainer commit -q -S --amend -m introduction
  INTRO=$(kp_git "$KP_REPO" rev-parse HEAD)
}

# bot_update: commit a point release with the script, and fetch its bundle back
# into the channel as $COMMIT.
bot_update() {
  local key="$TEST_ROOT/bot.key"
  install -m 600 "$BATS_FILE_TMPDIR/bot.sec" "$key"
  kp_valid point 7.3.12
  COMMIT=$(cd "$KP_REPO" && scripts/commit-kernel-update.sh \
    "$TEST_ROOT/point.patch" 7.3.12 "$key" "$TEST_ROOT/update.bundle")
  kp_git "$KP_REPO" fetch -q "$TEST_ROOT/update.bundle" refs/heads/kernel-update
  [[ "$(kp_git "$KP_REPO" rev-parse FETCH_HEAD)" == "$COMMIT" ]]
}

authenticate() { # END
  local cache
  cache=$(mktemp -d "$TEST_ROOT/cache.XXXXXX")
  XDG_CACHE_HOME="$cache" run guix git authenticate -r "$KP_REPO" --end="$1" "$INTRO" "$M"
  echo "authenticate $1: status=$status"
  echo "$output"
}

@test "CI-T375b the commit of commit-kernel-update.sh is accepted by a channel that authorizes its key" {
  make_channel
  authorize "$M" "$B"
  maintainer commit -q -S -m "authorize the bot"
  bot_update

  authenticate "$COMMIT"
  [[ "$status" -eq 0 ]]
}

@test "CI-T375b the commit of commit-kernel-update.sh is rejected by a channel that does not authorize its key" {
  make_channel
  bot_update

  # control: the channel up to the bot's commit is sound
  authenticate "$(kp_git "$KP_REPO" rev-parse HEAD)"
  [[ "$status" -eq 0 ]]

  authenticate "$COMMIT"
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"not signed by an authorized key"* ]]
}
