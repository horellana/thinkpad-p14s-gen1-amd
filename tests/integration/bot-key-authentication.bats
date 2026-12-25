#!/usr/bin/env bats
# What `guix git authenticate` accepts from a second (bot) key, on a throwaway
# channel with throwaway keys.  This records Guix's behaviour, which the bot's
# authorization and revocation procedures rely on.  Every check uses an empty
# authentication cache.

setup_file() {
  load ../helpers/common
  local d=${BATS_FILE_TMPDIR:?}
  export M_HOME="$d/maintainer" B_HOME="$d/bot" X_HOME="$d/expired"
  make_test_key "$M_HOME" "Fixture Maintainer <m@example.invalid>"
  make_test_key "$B_HOME" "Fixture Bot <b@example.invalid>"
  # created in 2020 and valid for one day
  mkdir -m 700 "$X_HOME"
  GNUPGHOME="$X_HOME" gpg --batch --quiet --faked-system-time '20200101T000000!' \
    --pinentry-mode loopback --passphrase '' \
    --quick-generate-key "Fixture Expired <x@example.invalid>" ed25519 sign 1d >/dev/null 2>&1
}

teardown_file() {
  local home
  for home in maintainer bot expired; do
    GNUPGHOME="${BATS_FILE_TMPDIR:?}/$home" gpgconf --kill all >/dev/null 2>&1 || true
  done
}

setup() {
  load ../helpers/common
  common_setup
  export GIT_CONFIG_NOSYSTEM=1
  command -v guix >/dev/null || skip "guix not found"
  REPO="$TEST_ROOT/channel"
  M=$(fingerprint "$M_HOME")
  B=$(fingerprint "$B_HOME")
  X=$(fingerprint "$X_HOME")
  make_channel
}

teardown() {
  common_teardown
}

fingerprint() { # HOME
  GNUPGHOME="$1" gpg --batch --list-keys --with-colons 2>/dev/null |
    awk -F: '/^fpr/ {print $10; exit}'
}

# g ARGS...: git in the channel with no hooks (guix installs some).
g() {
  git -C "${REPO:?}" -c user.name=test -c user.email=test@example.invalid \
    -c core.hooksPath=/dev/null "$@"
}

# signed HOME ARGS...: a git command that signs with HOME's key.
signed() {
  local home=$1
  shift
  GNUPGHOME="$home" g -c user.signingkey="$(fingerprint "$home")" -c gpg.program=gpg "$@"
}

# commit HOME MESSAGE: signed commit of whatever is staged.
commit() {
  signed "$1" commit -q -S --allow-empty -m "$2"
}

# authorize FINGERPRINT...: stage .guix-authorizations with these keys.
authorize() {
  local fpr
  {
    printf '(authorizations (version 0) ('
    for fpr in "$@"; do
      printf '("%s" (name "%s"))' "$fpr" "${fpr:0:8}"
    done
    printf '))\n'
  } >"$REPO/.guix-authorizations"
  g add .guix-authorizations
}

# keyring_commit NAME...: point the keyring branch at a commit whose files are
# the public keys NAME.key.
keyring_commit() {
  local name tree commit parent=()
  tree=$(for name in "$@"; do
    printf '100644 blob %s\t%s.key\n' "$(g hash-object -w "$TEST_ROOT/$name.pub")" "$name"
  done | g mktree)
  if g rev-parse -q --verify refs/heads/keyring >/dev/null; then
    parent=(-p "$(g rev-parse refs/heads/keyring)")
  fi
  commit=$(g -c commit.gpgsign=false commit-tree "${parent[@]}" -m keyring "$tree")
  g update-ref refs/heads/keyring "$commit"
}

# make_channel: branch keyring with the three public keys, and master with the
# introduction commit, signed by the maintainer and authorizing only them.
make_channel() {
  git init -q -b master "$REPO"
  GNUPGHOME="$M_HOME" gpg --batch --armor --export >"$TEST_ROOT/maintainer.pub"
  GNUPGHOME="$B_HOME" gpg --batch --armor --export >"$TEST_ROOT/bot.pub"
  GNUPGHOME="$X_HOME" gpg --batch --armor --export >"$TEST_ROOT/expired.pub"
  keyring_commit maintainer bot expired
  authorize "$M"
  commit "$M_HOME" introduction
  INTRO=$(g rev-parse HEAD)
}

# authenticate: authenticate up to HEAD, with an empty cache.
authenticate() {
  local end cache
  end=$(g rev-parse HEAD)
  cache=$(mktemp -d "$TEST_ROOT/cache.XXXXXX")
  XDG_CACHE_HOME="$cache" run guix git authenticate -r "$REPO" --end="$end" "$INTRO" "$M"
  echo "authenticate $(g log -1 --format=%s "$end"): status=$status"
  echo "$output"
}

accepted() {
  authenticate
  [[ "$status" -eq 0 ]]
}

rejected() {
  authenticate
  [[ "$status" -ne 0 ]]
}

@test "CI-T375 the bot's commit is rejected while its parent does not authorize the bot" {
  accepted
  commit "$B_HOME" "bot without authorization"
  rejected
  [[ "$output" == *"not signed by an authorized key"* ]]
}

@test "CI-T375 the bot cannot authorize itself" {
  authorize "$M" "$B"
  commit "$B_HOME" "bot adds the bot"
  rejected
  [[ "$output" == *"not signed by an authorized key"* ]]
}

@test "CI-T375 the bot is accepted on top of the maintainer's authorizing commit and later commits" {
  authorize "$M" "$B"
  commit "$M_HOME" "authorize the bot"
  commit "$B_HOME" "bot right after"
  accepted
  commit "$M_HOME" "maintainer goes on"
  commit "$B_HOME" "bot on top of a later commit"
  accepted
}

@test "CI-T375 after the bot is removed its old commits stay valid and new ones are rejected" {
  authorize "$M" "$B"
  commit "$M_HOME" "authorize the bot"
  commit "$B_HOME" "bot before removal"
  authorize "$M"
  commit "$M_HOME" "remove the bot"
  accepted
  commit "$B_HOME" "bot after removal"
  rejected
  [[ "$output" == *"not signed by an authorized key"* ]]
}

@test "CI-T375 the bot's merge is rejected when a parent does not authorize the bot" {
  g branch side
  authorize "$M" "$B"
  commit "$M_HOME" "authorize the bot"
  g checkout -q side
  echo side >"$REPO/side"
  g add side
  commit "$M_HOME" "side branch without the bot"
  g checkout -q master

  # control: the maintainer can merge the two
  g checkout -q -b by-maintainer
  signed "$M_HOME" merge -q --no-ff -S -m "maintainer merge" side
  accepted

  g checkout -q master
  signed "$B_HOME" merge -q --no-ff -S -m "bot merge" side
  [[ "$(g rev-list --parents -n 1 HEAD | wc -w)" -eq 3 ]]
  rejected
  [[ "$output" == *"not signed by an authorized key"* ]]
}

@test "CI-T375 the bot can remove the maintainer, whose next commit is then rejected" {
  authorize "$M" "$B"
  commit "$M_HOME" "authorize the bot"
  authorize "$B"
  commit "$B_HOME" "bot removes the maintainer"
  accepted
  commit "$M_HOME" "maintainer after removal"
  rejected
  [[ "$output" == *"not signed by an authorized key"* ]]
}

@test "CI-T375 a commit made with a key that is past its expiry date is accepted" {
  authorize "$M" "$X"
  commit "$M_HOME" "authorize the expired key"
  # the key is expired today
  [[ "$(GNUPGHOME="$X_HOME" gpg --batch --list-keys --with-colons |
    awk -F: '/^pub/ {print $2; exit}')" == e ]]
  # sign as of the day the key was valid
  printf '#!/usr/bin/env bash\nexec gpg --faked-system-time "20200101T000100!" "$@"\n' \
    >"$TEST_ROOT/old-gpg"
  chmod +x "$TEST_ROOT/old-gpg"
  GNUPGHOME="$X_HOME" g -c user.signingkey="$X" -c gpg.program="$TEST_ROOT/old-gpg" \
    commit -q -S --allow-empty -m "signed by the expired key"
  [[ "$(g cat-file commit HEAD)" == *"BEGIN PGP SIGNATURE"* ]]
  accepted
}

@test "CI-T375 deleting the bot's public key from the keyring branch breaks its old commits" {
  authorize "$M" "$B"
  commit "$M_HOME" "authorize the bot"
  commit "$B_HOME" "bot commit"
  authorize "$M"
  commit "$M_HOME" "remove the bot"
  accepted

  keyring_commit maintainer expired
  rejected
  [[ "$output" == *"is missing"* ]]
}
