#!/usr/bin/env bats
# scripts/update-linux.sh keeps the verified linux-<ver>.tar.sign under
# keys/signatures/ on success and writes nothing there on any failure.
# Same fixtures as update-linux.bats (tests/fixtures/update-linux/lib.bash).

bats_require_minimum_version 1.5.0

setup_file() {
  load ../helpers/common
  load ../fixtures/update-linux/lib
  ul_make_keys
}

teardown_file() {
  load ../helpers/common
  load ../fixtures/update-linux/lib
  ul_kill_agents
}

setup() {
  load ../helpers/common
  load ../fixtures/update-linux/lib
  common_setup
  ul_setup
}

teardown() {
  common_teardown
}

SIG_DIR=keys/signatures

# seed_signatures: an earlier release's signature already stored, so that
# "unchanged" is not satisfied by an absent directory.
seed_signatures() {
  mkdir -p "$UL_REPO/$SIG_DIR"
  cp "$(ul_mirror_file 7.3.6 tar.sign)" "$UL_REPO/$SIG_DIR/linux-7.3.6.tar.sign"
  before=$(tree_checksum "$UL_REPO/keys")
}

assert_signatures_unchanged() {
  [[ "$status" -ne 0 ]]
  [[ "$(tree_checksum "$UL_REPO/keys")" == "$before" ]]
}

assert_signature_stored() { # VERSION
  local stored="$UL_REPO/$SIG_DIR/linux-$1.tar.sign"
  [[ -f "$stored" ]]
  cmp "$stored" "$(ul_mirror_file "$1" tar.sign)"
  # and it verifies the new version's .tar against the pinned keyring
  gpgv --keyring "$UL_KEYRING" "$stored" "$UL_WORK/build-$1/linux-$1.tar" 2>/dev/null
}

@test "T135 a patch release stores the verified signature byte for byte" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  ul_write_releases 7.3.7

  ul_run --no-build
  [[ "$status" -eq 0 ]]
  assert_signature_stored 7.3.7
}

@test "T135 a series jump stores the signature of the new version" {
  ul_make_repo 7.3.6
  ul_make_release 7.4
  ul_write_releases 7.4

  ul_run --no-build
  [[ "$status" -eq 0 ]]
  assert_signature_stored 7.4
}

@test "T135 an update keeps the signatures already stored" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  ul_write_releases 7.3.7
  seed_signatures

  ul_run --no-build
  [[ "$status" -eq 0 ]]
  assert_signature_stored 7.3.7
  cmp "$UL_REPO/$SIG_DIR/linux-7.3.6.tar.sign" "$(ul_mirror_file 7.3.6 tar.sign)"
}

@test "T136 a tampered tarball leaves keys/signatures unchanged" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  ul_tamper_release 7.3.7
  ul_write_releases 7.3.7
  seed_signatures

  ul_run --no-build
  assert_signatures_unchanged
}

@test "T136 a bad signature does not create keys/signatures when none existed" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  ul_tamper_release 7.3.7
  ul_write_releases 7.3.7

  ul_run --no-build
  [[ "$status" -ne 0 ]]
  [[ ! -e "$UL_REPO/$SIG_DIR" ]]
}

@test "T136 a missing signature on the mirror leaves keys/signatures unchanged" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  rm "$(ul_mirror_file 7.3.7 tar.sign)"
  ul_write_releases 7.3.7
  seed_signatures

  ul_run --no-build
  assert_signatures_unchanged
}

@test "T136 a timeout fetching the signature leaves keys/signatures unchanged" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  ul_write_releases 7.3.7
  seed_signatures
  export CURL_STUB_TIMEOUT_MATCH=linux-7.3.7.tar.sign

  ul_run --no-build
  assert_signatures_unchanged
}

@test "T136 a guix hash failure leaves keys/signatures unchanged" {
  mkdir -p "$TEST_ROOT/gbin"
  cat >"$TEST_ROOT/gbin/guix" <<EOS
#!/usr/bin/env bash
if [[ "\${1:-}" == hash ]]; then
  echo "guix hash \${*:2}" >>"\$STUB_LOG"
  echo "guix: hash failed (fixture)" >&2
  exit 1
fi
exec "$REPO_ROOT/tests/stubs/guix" "\$@"
EOS
  chmod +x "$TEST_ROOT/gbin/guix"
  export PATH="$TEST_ROOT/gbin:$PATH"
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  ul_write_releases 7.3.7
  seed_signatures

  ul_run --no-build
  assert_signatures_unchanged
  command grep -q '^guix hash ' "$STUB_LOG"
}

@test "T136 a failing olddefconfig on a series jump leaves keys/signatures unchanged" {
  ul_make_repo 7.3.6
  UL_FAIL_OLDDEFCONFIG=1 ul_make_release 7.4
  ul_write_releases 7.4
  seed_signatures

  ul_run --no-build
  assert_signatures_unchanged
  command grep -q '^make .*olddefconfig' "$STUB_LOG"
}

@test "T136 an upstream older than the package leaves keys/signatures unchanged" {
  ul_make_repo 7.3.7
  ul_make_release 7.3.6
  ul_write_releases 7.3.6
  mkdir -p "$UL_REPO/$SIG_DIR"
  cp "$(ul_mirror_file 7.3.6 tar.sign)" "$UL_REPO/$SIG_DIR/linux-7.3.7.tar.sign"
  before=$(tree_checksum "$UL_REPO/keys")

  ul_run --no-build
  assert_signatures_unchanged
}
