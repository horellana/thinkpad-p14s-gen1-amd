#!/usr/bin/env bats
# scripts/commit-kernel-update.sh PATCH VERSION KEY_FILE OUT_BUNDLE: signs the
# checked tree with the bot's key.  Every key is a throwaway one, and gpg is
# wrapped to log each call.  Fixtures: tests/fixtures/kernel-update/patches.

# status, output and stderr are set by run in the helpers of the same test.
# shellcheck disable=SC2030,SC2031

bats_require_minimum_version 1.5.0

setup_file() {
  load ../helpers/common
  local d=${BATS_FILE_TMPDIR:?}
  make_test_key "$d/bot" "Fixture Bot Key <bot-key@example.invalid>"
  make_test_key "$d/caller" "Fixture Caller <caller@example.invalid>"
  GNUPGHOME="$d/bot" gpg --batch --armor --export-secret-keys >"$d/bot.sec"
  GNUPGHOME="$d/bot" gpg --batch --armor --export >"$d/bot.pub"
  GNUPGHOME="$d/caller" gpg --batch --armor --export-secret-keys >"$d/caller.sec"
  mkdir -m 700 "$d/locked"
  GNUPGHOME="$d/locked" gpg --batch --quiet --pinentry-mode loopback --passphrase secret \
    --quick-generate-key "Fixture Locked <locked@example.invalid>" ed25519 sign never \
    >/dev/null 2>&1
  GNUPGHOME="$d/locked" gpg --batch --armor --pinentry-mode loopback --passphrase secret \
    --export-secret-keys >"$d/locked.sec"
  command grep -q 'PRIVATE KEY BLOCK' "$d/bot.sec"
  command grep -q 'PRIVATE KEY BLOCK' "$d/locked.sec"
}

teardown_file() {
  local home
  for home in bot caller locked; do
    GNUPGHOME="${BATS_FILE_TMPDIR:?}/$home" gpgconf --kill all >/dev/null 2>&1 || true
  done
}

MARKER=KEYMARKER-3f9a1c

setup() {
  load ../helpers/common
  load ../fixtures/kernel-update/patches/lib
  common_setup
  kp_make_repo 7.3.11
  # the caller has a key of its own and a git identity that must not be used
  gpg --batch --quiet --import "$BATS_FILE_TMPDIR/caller.sec" 2>/dev/null
  cat >"$HOME/.gitconfig" <<CONFIG
[user]
	name = Caller Name
	email = caller@example.invalid
[commit]
	gpgsign = true
CONFIG
  # the key file carries a marker in an armor header, which gpg ignores
  KEY="$TEST_ROOT/bot.key"
  sed "/BEGIN PGP PRIVATE KEY BLOCK/a Comment: $MARKER" "$BATS_FILE_TMPDIR/bot.sec" >"$KEY"
  chmod 600 "$KEY"
  BUNDLE="$TEST_ROOT/update.bundle"
  kp_valid point 7.3.12

  REAL_GPG=$(command -v gpg)
  export REAL_GPG
  export GPG_LOG="$TEST_ROOT/gpg.log"
  : >"$GPG_LOG"
  mkdir "$TEST_ROOT/gpgbin"
  cat >"$TEST_ROOT/gpgbin/gpg" <<'WRAPPER'
#!/usr/bin/env bash
home=${GNUPGHOME:-$HOME/.gnupg}
prev=
for arg in "$@"; do
  [[ "$prev" == --homedir ]] && home=$arg
  [[ "$arg" == --homedir=* ]] && home=${arg#--homedir=}
  prev=$arg
done
printf '%s\t%s\n' "$home" "$*" >>"$GPG_LOG"
exec "$REAL_GPG" "$@"
WRAPPER
  chmod +x "$TEST_ROOT/gpgbin/gpg"
  cp "$TEST_ROOT/gpgbin/gpg" "$TEST_ROOT/gpgbin/gpg2"
  WRAPPED_PATH="$TEST_ROOT/gpgbin:$PATH"
}

teardown() {
  common_teardown
}

# commit_update [PATCH_NAME [VERSION [KEY [BUNDLE]]]]
commit_update() {
  cd "$KP_REPO" || return 1
  PATH="$WRAPPED_PATH" run --separate-stderr timeout 120 \
    "$KP_REPO/scripts/commit-kernel-update.sh" \
    "$TEST_ROOT/${1:-point}.patch" "${2:-7.3.12}" "${3:-$KEY}" "${4:-$BUNDLE}" </dev/null
  cd "$TEST_ROOT" || return 1
  echo "status=$status"
  echo "stdout: $output"
  echo "stderr: $stderr"
}

assert_committed() {
  [[ "$status" -eq 0 ]]
  [[ "$output" =~ ^[0-9a-f]{40}$ ]]
  [[ -s "$BUNDLE" ]]
  COMMIT=$output
}

assert_not_committed() {
  [[ "$status" -eq 1 ]]
  [[ -z "$output" ]]
  [[ -n "$stderr" ]]
  [[ ! -e "$BUNDLE" ]]
}

# next_bundle: a path that does not exist yet, for the run after a success.
next_bundle() {
  BUNDLE="$TEST_ROOT/next-$RANDOM$RANDOM.bundle"
  [[ ! -e "$BUNDLE" ]]
}

# unbundle: a copy of the base repository holding the bundle's commit.
unbundle() {
  VIEW=$(mktemp -d "$TEST_ROOT/view.XXXXXX")
  git clone -q --bare "$KP_REPO" "$VIEW"
  git -C "$VIEW" bundle unbundle "$BUNDLE" >/dev/null
}

@test "CI-T370 the bundle holds one commit on HEAD with the checked tree" {
  local base checked
  base=$(git -C "$KP_REPO" rev-parse HEAD)
  checked=$(cd "$KP_REPO" && scripts/check-kernel-update.sh "$TEST_ROOT/point.patch" 7.3.12)
  [[ "$checked" == "tree $KP_TREE" ]]
  # changes waiting in the caller's checkout must not reach the commit
  echo 'echo staged' >"$KP_REPO/staged.sh"
  git -C "$KP_REPO" add staged.sh
  echo ';; unstaged' >>"$KP_REPO/$KP_SCM"

  commit_update
  assert_committed
  unbundle
  [[ "$(git -C "$VIEW" rev-list --parents -n 1 "$COMMIT")" == "$COMMIT $base" ]]
  [[ "$(git -C "$VIEW" rev-parse "$COMMIT^{tree}")" == "$KP_TREE" ]]
  # nothing else travels in the bundle
  [[ "$(git -C "$VIEW" bundle list-heads "$BUNDLE" | cut -d' ' -f1)" == "$COMMIT" ]]
}

@test "CI-T370 the commit carries a good signature of the bot's key, not made with SHA-1" {
  local fpr raw algo
  fpr=$(GNUPGHOME="$BATS_FILE_TMPDIR/bot" gpg --batch --list-keys --with-colons |
    awk -F: '/^fpr/ {print $10; exit}')

  commit_update
  assert_committed
  unbundle
  raw=$(GNUPGHOME="$BATS_FILE_TMPDIR/bot" git -C "$VIEW" verify-commit --raw "$COMMIT" 2>&1)
  echo "$raw"
  [[ "$raw" == *"[GNUPG:] GOODSIG "* ]]
  [[ "$raw" == *"[GNUPG:] VALIDSIG $fpr "* ]]
  # VALIDSIG fpr date time expire version reserved pubkey-algo hash-algo ...
  algo=$(awk '$2 == "VALIDSIG" {print $10}' <<<"$raw")
  # 8 to 11 are the SHA-2 family; 1 is MD5 and 2 is SHA-1
  [[ "$algo" =~ ^(8|9|10|11)$ ]]
}

# refused_without_gpg PATCH_NAME
refused_without_gpg() {
  : >"$GPG_LOG"
  commit_update "$1"
  assert_not_committed
  cat "$GPG_LOG"
  [[ ! -s "$GPG_LOG" ]]
}

@test "CI-T371 a refused patch never reaches gpg and leaves no bundle" {
  # control: a correct patch is signed through the logged gpg
  commit_update
  assert_committed
  [[ -s "$GPG_LOG" ]]
  next_bundle

  kp_begin
  kp_bump 7.3.12
  echo 'echo extra' >"$KP_SCRATCH/scripts/extra.sh"
  kp_end extra
  refused_without_gpg extra

  kp_begin
  kp_bump 7.3.12
  sed -i '/^(define %linux-hash /s/$/ (system* "id")/' "$KP_SCRATCH/$KP_SCM"
  kp_end code
  refused_without_gpg code

  kp_begin
  kp_bump 7.3.12
  ln -sfn /etc/passwd "$KP_SCRATCH/$KP_SCM"
  kp_end link
  refused_without_gpg link

  : >"$TEST_ROOT/empty.patch"
  refused_without_gpg empty

  : >"$GPG_LOG"
  commit_update point 7.3.13
  assert_not_committed
  [[ ! -s "$GPG_LOG" ]]
}

# refused_key KEY_FILE
refused_key() {
  commit_update point 7.3.12 "$1"
  # 124 would mean it was still waiting when the time limit ended
  assert_not_committed
}

# control_key: the good key signs, so the refusals are about the key.
control_key() {
  commit_update
  assert_committed
  next_bundle
}

@test "CI-T372 a key file that is missing, empty or not a key is refused" {
  control_key
  refused_key "$TEST_ROOT/no-such-key"

  : >"$TEST_ROOT/empty.key"
  chmod 600 "$TEST_ROOT/empty.key"
  refused_key "$TEST_ROOT/empty.key"

  printf 'not a key\n' >"$TEST_ROOT/garbage.key"
  chmod 600 "$TEST_ROOT/garbage.key"
  refused_key "$TEST_ROOT/garbage.key"
}

@test "CI-T372 a key file that others can read is refused" {
  control_key
  local mode
  for mode in 644 640 604; do
    chmod "$mode" "$KEY"
    echo "mode $mode"
    refused_key "$KEY"
  done
}

@test "CI-T372 a public key without its secret part is refused" {
  control_key
  cp "$BATS_FILE_TMPDIR/bot.pub" "$TEST_ROOT/public.key"
  chmod 600 "$TEST_ROOT/public.key"
  refused_key "$TEST_ROOT/public.key"
}

@test "CI-T372 a key with a passphrase is refused without waiting for it" {
  control_key
  cp "$BATS_FILE_TMPDIR/locked.sec" "$TEST_ROOT/locked.key"
  chmod 600 "$TEST_ROOT/locked.key"
  refused_key "$TEST_ROOT/locked.key"
}

# assert_no_key_left SAID: neither SAID, the gpg log nor any file holds the key,
# and no GnuPG home with a secret key is left behind.
assert_no_key_left() {
  local home
  sed -n '/^$/,/^-----END/p' "$BATS_FILE_TMPDIR/bot.sec" |
    command grep -E '^[A-Za-z0-9+/=]{20,}$' >"$BATS_TEST_TMPDIR/patterns"
  [[ -s "$BATS_TEST_TMPDIR/patterns" ]]
  echo "$MARKER" >>"$BATS_TEST_TMPDIR/patterns"

  printf '%s\n' "$1" >"$BATS_TEST_TMPDIR/said"
  run command grep -F -f "$BATS_TEST_TMPDIR/patterns" "$BATS_TEST_TMPDIR/said" "$GPG_LOG"
  [[ "$status" -eq 1 ]]

  # bot.key is the input of the script and locked.key is another key
  run command grep -rlF -f "$BATS_TEST_TMPDIR/patterns" "$TEST_ROOT" \
    --exclude=bot.key --exclude=patterns
  echo "files holding the key: $output"
  [[ "$status" -eq 1 ]]

  # secret keys on disk: only the caller's own
  run find "$TEST_ROOT" -path "$GNUPGHOME" -prune -o -path '*private-keys-v1.d/*' -print
  echo "secret keys left: $output"
  [[ -z "$output" ]]

  # every other GnuPG home that gpg was given is gone
  while IFS= read -r home; do
    [[ "$home" == "$GNUPGHOME" ]] && continue
    echo "gpg home used: $home"
    [[ ! -e "$home" ]]
  done < <(cut -f1 "$GPG_LOG" | sort -u)
}

caller_keys() {
  (cd "${GNUPGHOME:?}" && find . -type f -print0 | sort -z | xargs -0 -r sha256sum)
}

@test "CI-T373 after signing, the key is nowhere and the caller's GnuPG home is untouched" {
  local before homes
  before=$(caller_keys)
  [[ "$before" == *private-keys-v1.d* ]]

  commit_update
  assert_committed
  # a home other than the caller's was used
  homes=$(cut -f1 "$GPG_LOG" | sort -u)
  command grep -qvxF "$GNUPGHOME" <<<"$homes"
  assert_no_key_left "$output"$'\n'"$stderr"
  [[ "$(caller_keys)" == "$before" ]]
}

@test "CI-T373 after a failure, the key is nowhere and the caller's GnuPG home is untouched" {
  local before
  before=$(caller_keys)

  # control, so that a failure below is not the script always failing
  commit_update
  assert_committed
  next_bundle

  # fails after the key was used: the bundle cannot be written
  : >"$GPG_LOG"
  commit_update point 7.3.12 "$KEY" "$TEST_ROOT/no-such-dir/update.bundle"
  [[ "$status" -eq 1 ]]
  [[ -z "$output" ]]
  assert_no_key_left "$stderr"

  # fails while signing: the key has a passphrase
  cp "$BATS_FILE_TMPDIR/locked.sec" "$TEST_ROOT/locked.key"
  chmod 600 "$TEST_ROOT/locked.key"
  : >"$GPG_LOG"
  commit_update point 7.3.12 "$TEST_ROOT/locked.key"
  assert_not_committed
  assert_no_key_left "$stderr"

  # refused patch
  : >"$GPG_LOG"
  commit_update point 7.3.13
  assert_not_committed
  assert_no_key_left "$stderr"
  [[ "$(caller_keys)" == "$before" ]]
}

install_hooks() {
  local hook
  mkdir -p "$KP_REPO/.git/hooks"
  for hook in pre-commit prepare-commit-msg commit-msg post-commit post-checkout \
    post-index-change reference-transaction pre-auto-gc; do
    printf '#!/usr/bin/env bash\necho %s >>"%s"\n' "$hook" "$TEST_ROOT/hooks.ran" \
      >"$KP_REPO/.git/hooks/$hook"
    chmod +x "$KP_REPO/.git/hooks/$hook"
  done
}

@test "CI-T374 the caller's branches, tree and git configuration stay as they were" {
  git -C "$KP_REPO" branch other
  echo 'echo staged' >"$KP_REPO/staged.sh"
  git -C "$KP_REPO" add staged.sh
  echo ';; unstaged' >>"$KP_REPO/$KP_SCM"
  echo untracked >"$KP_REPO/untracked"
  local before global
  before=$(kp_state)
  global=$(sha256sum "$HOME/.gitconfig")

  commit_update
  assert_committed
  [[ "$(kp_state)" == "$before" ]]
  [[ "$(sha256sum "$HOME/.gitconfig")" == "$global" ]]
}

@test "CI-T374 the repository's hooks do not run" {
  install_hooks
  # control: these hooks do run for an ordinary ref update
  git -C "$KP_REPO" branch probe
  [[ -s "$TEST_ROOT/hooks.ran" ]]
  git -C "$KP_REPO" branch -q -D probe
  : >"$TEST_ROOT/hooks.ran"

  commit_update
  assert_committed
  cat "$TEST_ROOT/hooks.ran"
  [[ ! -s "$TEST_ROOT/hooks.ran" ]]
}

# identity: author and committer of the bundled commit.
identity() {
  unbundle
  git -C "$VIEW" log -1 --format='%an <%ae>%n%cn <%ce>' "$COMMIT"
}

@test "CI-T376 the commit has the English update message" {
  commit_update
  assert_committed
  unbundle
  [[ "$(git -C "$VIEW" log -1 --format=%s "$COMMIT")" == "chore: update the kernel to 7.3.12" ]]
  run command grep -P '[^\x00-\x7F]' <(git -C "$VIEW" log -1 --format=%B "$COMMIT")
  [[ "$status" -eq 1 ]]
}

@test "CI-T376 author and committer are a fixed bot identity, whatever the caller's is" {
  local first second
  commit_update
  assert_committed
  first=$(identity)
  echo "$first"
  [[ "$(sort -u <<<"$first" | wc -l)" -eq 1 ]]
  [[ "$first" != *"Caller Name"* ]]
  [[ "$first" != *"caller@example.invalid"* ]]
  [[ "$first" =~ ^[^\<]+\ \<[^\>]+\> ]]
  next_bundle

  printf '[user]\n\tname = Someone Else\n\temail = else@example.invalid\n' >"$HOME/.gitconfig"
  git -C "$KP_REPO" config user.name "Repo Name"
  git -C "$KP_REPO" config user.email repo@example.invalid
  export GIT_AUTHOR_NAME="Env Author" GIT_AUTHOR_EMAIL=env@example.invalid
  export GIT_COMMITTER_NAME="Env Committer" GIT_COMMITTER_EMAIL=envc@example.invalid
  export EMAIL=mail@example.invalid

  commit_update
  assert_committed
  second=$(identity)
  echo "$second"
  [[ "$second" == "$first" ]]
}
