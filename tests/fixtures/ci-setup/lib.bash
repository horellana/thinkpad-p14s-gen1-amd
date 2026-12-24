# shellcheck shell=bash
# Fixtures for tests/unit/ci-setup.bats (ci/setup-guix.sh). Load after
# tests/helpers/common. Everything is generated at test time, offline.
#
# Lock file format used here (and expected of the real ci/guix-install.lock):
# plain KEY=value lines with keys GUIX_TARBALL, GUIX_TARBALL_SHA256,
# GUIX_INSTALLER_SHA256, GUIX_INSTALLER_COMMIT and GUIX_KEY_FINGERPRINT_1..3.
# The installer is a vendored local file (CI_GUIX_INSTALLER), never a URL.

CS_FIXTURES="$REPO_ROOT/tests/fixtures/ci-setup"
CS_TARBALL=guix-binary-1.5.0.x86_64-linux.tar.xz

# cs_fpr HOMEDIR: primary-key fingerprint of the only key in HOMEDIR.
cs_fpr() {
  GNUPGHOME="$1" gpg --batch --with-colons --list-keys 2>/dev/null |
    awk -F: '$1 == "fpr" { print $10; exit }'
}

# cs_subkey_fpr HOMEDIR: fingerprint of the first subkey.
cs_subkey_fpr() {
  GNUPGHOME="$1" gpg --batch --with-colons --list-keys 2>/dev/null |
    awk -F: '$1 == "sub" { s = 1; next } s && $1 == "fpr" { print $10; exit }'
}

# cs_make_keys: pinned keys A, B, C, one unpinned key U, and S, a key whose
# subkey signs. Call from setup_file.
cs_make_keys() {
  local k
  for k in A B C U S; do
    make_test_key "$BATS_FILE_TMPDIR/key$k" "Fixture $k <$k@example.invalid>"
  done
  GNUPGHOME="$BATS_FILE_TMPDIR/keyS" gpg --batch --quiet --pinentry-mode loopback \
    --passphrase '' --quick-add-key "$(cs_fpr "$BATS_FILE_TMPDIR/keyS")" ed25519 sign never \
    >/dev/null 2>&1
}

cs_kill_agents() {
  local k
  for k in A B C U S; do
    GNUPGHOME="$BATS_FILE_TMPDIR/key$k" gpgconf --kill all >/dev/null 2>&1 || true
  done
}

# cs_write_keys KEYID...: armored public keys of the given fixture keys into
# the key file the script reads.
cs_write_keys() {
  local k
  : >"$CI_GUIX_KEYS"
  for k in "$@"; do
    GNUPGHOME="$BATS_FILE_TMPDIR/key$k" gpg --batch --armor --export >>"$CI_GUIX_KEYS"
  done
}

# cs_write_lock KEYID1 KEYID2 KEYID3: lock pinning those keys, with the current
# tarball and installer.
cs_write_lock() {
  local tar_sha inst_sha
  tar_sha=$(sha256sum "$CS_MIRROR/$CS_TARBALL")
  inst_sha=$(sha256sum "$CS_INSTALLER")
  {
    echo "GUIX_TARBALL=$CS_TARBALL"
    echo "GUIX_TARBALL_SHA256=${tar_sha%% *}"
    echo "GUIX_INSTALLER_SHA256=${inst_sha%% *}"
    echo "GUIX_INSTALLER_COMMIT=0123456789abcdef0123456789abcdef01234567"
    echo "GUIX_KEY_FINGERPRINT_1=$(cs_fpr "$BATS_FILE_TMPDIR/key$1")"
    echo "GUIX_KEY_FINGERPRINT_2=$(cs_fpr "$BATS_FILE_TMPDIR/key$2")"
    echo "GUIX_KEY_FINGERPRINT_3=$(cs_fpr "$BATS_FILE_TMPDIR/key$3")"
  } >"$CI_GUIX_LOCK"
}

# cs_lock_set KEY VALUE / cs_lock_drop KEY: edit the test lock.
cs_lock_set() {
  sed -i "s|^$1=.*|$1=$2|" "$CI_GUIX_LOCK"
}
cs_lock_drop() {
  sed -i "/^$1=/d" "$CI_GUIX_LOCK"
}

# cs_sign KEYHOME FILE SIG [LOCAL_USER]: detached binary signature.
cs_sign() {
  local -a user=()
  [[ -n "${4:-}" ]] && user=(--local-user "$4")
  rm -f "$3"
  GNUPGHOME="$1" gpg --batch --quiet --pinentry-mode loopback --passphrase '' \
    "${user[@]}" --detach-sign --output "$3" "$2"
}

# cs_setup: call after common_setup. Builds the mirror, installer, key file,
# lock and a repo copy (CS_REPO) that holds ci/setup-guix.sh when it exists,
# and exports what the script reads. The lock and keys are also placed at the
# default locations inside the copy.
cs_setup() {
  CS_WORK="$TEST_ROOT/work"
  CS_MIRROR="$CS_WORK/mirror"
  CS_INSTALLER="$CS_WORK/installer/guix-install.sh"
  CS_REPO="$TEST_ROOT/repo"
  CS_OUT="$TEST_ROOT/installer-out"
  mkdir -p "$CS_MIRROR" "$CS_WORK/installer" "$CS_REPO/ci" "$CS_OUT" "$TEST_ROOT/runner"

  REAL_CURL="$(command -v curl)"
  export REAL_CURL
  export PATH="$CS_FIXTURES/bin:$PATH"
  export STUB_LOG="$TEST_ROOT/stub.log"
  : >"$STUB_LOG"
  export CI_FIXTURE_OUT="$CS_OUT"
  export RUNNER_TEMP="$TEST_ROOT/runner"
  export GITHUB_PATH="$TEST_ROOT/github_path"
  : >"$GITHUB_PATH"
  export GITHUB_ENV="$TEST_ROOT/github_env"
  : >"$GITHUB_ENV"
  mkdir -p "$CS_WORK/certs"
  echo "placeholder CA bundle" >"$CS_WORK/certs/ca-certificates.crt"
  export CI_GUIX_CERT_DIR="$CS_WORK/certs"
  export CI_GUIX_MIRROR="file://$CS_MIRROR"
  export CI_GUIX_LOCK="$CS_REPO/ci/guix-install.lock"
  export CI_GUIX_KEYS="$CS_REPO/ci/guix-release-keys.asc"
  export CI_GUIX_INSTALLER="$CS_INSTALLER"

  { echo "fixture guix binary tarball"; head -c 4096 /dev/urandom; } >"$CS_MIRROR/$CS_TARBALL"
  cs_sign "$BATS_FILE_TMPDIR/keyA" "$CS_MIRROR/$CS_TARBALL" "$CS_MIRROR/$CS_TARBALL.sig"
  cp "$CS_FIXTURES/installer.sh" "$CS_INSTALLER"
  cp "$CS_FIXTURES/channels.lock" "$CS_REPO/ci/channels.lock"
  if [[ -f "$REPO_ROOT/ci/setup-guix.sh" ]]; then
    cp "$REPO_ROOT/ci/setup-guix.sh" "$CS_REPO/ci/setup-guix.sh"
  fi
  cs_write_keys A B C
  cs_write_lock A B C
}

# cs_run: run the copied script from the root of the copy; sets status, output
# and stderr. Fails the test (instead of reporting status 127) when the script
# does not exist yet.
cs_run() {
  if [[ ! -f "$CS_REPO/ci/setup-guix.sh" ]]; then
    echo "ci/setup-guix.sh does not exist" >&2
    return 1
  fi
  cd "$CS_REPO" || return 1
  run --separate-stderr timeout 120 bash "$CS_REPO/ci/setup-guix.sh" </dev/null
}

cs_installer_ran() { [[ -s "$CS_OUT/installer.ran" ]]; }

# cs_log_has_pull: succeeds when "guix pull" was called.
cs_log_has_pull() { command grep -q '^guix pull' "$STUB_LOG"; }

# cs_pull_profile: the --profile value of the logged "guix pull".
cs_pull_profile() {
  sed -n '/^guix pull /s/.* --profile=\([^ ]*\).*/\1/p' "$STUB_LOG" | head -n 1
}

# cs_lock_value FILE KEY: value of KEY=value (surrounding quotes stripped).
cs_lock_value() {
  local v
  v=$(sed -n "s/^$2=//p" "$1" | head -n 1)
  v=${v#\"}
  printf '%s\n' "${v%\"}"
}
