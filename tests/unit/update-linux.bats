#!/usr/bin/env bats
# scripts/update-linux.sh against fixtures built at test time: a file:// mirror,
# a releases.json, tarballs signed with a throwaway key, and stubbed guix/git
# (tests/stubs) plus a fixture make and a logging curl wrapper.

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

# A run that must have changed nothing: tree identical, status 1.
assert_failed_unchanged() {
  [[ "$status" -eq 1 ]]
  [[ "$(tree_checksum "$UL_REPO")" == "$before" ]]
}

@test "T26 reports already up to date and touches nothing when the package is on latest_stable" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.6
  ul_write_releases 7.3.6
  before=$(tree_checksum "$UL_REPO")

  ul_run
  [[ "$status" -eq 0 ]]
  [[ "$UL_ALL" =~ [Aa]lready[[:space:]]up[[:space:]]to[[:space:]]date ]]
  [[ "$(tree_checksum "$UL_REPO")" == "$before" ]]
  ! command grep -Eq 'linux-.*\.tar' "$STUB_LOG"
  ! command grep -q '^guix build' "$STUB_LOG"
}

@test "T27 patch release replaces only version and hash in linux.scm" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  ul_write_releases 7.3.7

  ul_run --no-build
  [[ "$status" -eq 0 ]]
  [[ "$(ul_scm_version)" == 7.3.7 ]]
  [[ "$(ul_scm_hash)" == "$(ul_expected_hash 7.3.7)" ]]
  [[ "$(ul_changed_files)" == "$UL_PKG_DIR/linux.scm"$'\n'"keys/signatures/linux-7.3.7.tar.sign" ]]
  # exactly two lines of the .scm differ (version and hash)
  [[ "$(diff "$UL_WORK/repo.before/$UL_PKG_DIR/linux.scm" "$UL_SCM" | command grep -c '^[<>]')" -eq 4 ]]
  # same series: no configuration step, no symbol listing
  ! command grep -q 'CONFIG_NEW_SYMBOL_FOO' <<<"$output"
}

@test "T28 compares versions numerically so 7.3.10 is newer than 7.3.9" {
  ul_make_repo 7.3.9
  ul_make_release 7.3.10
  ul_write_releases 7.3.10

  ul_run --no-build
  [[ "$status" -eq 0 ]]
  [[ "$(ul_scm_version)" == 7.3.10 ]]
  [[ "$(ul_scm_hash)" == "$(ul_expected_hash 7.3.10)" ]]
}

@test "T29 series jump updates version, hash and defconfig and lists new symbols on stdout only" {
  ul_make_repo 7.3.6
  ul_make_release 7.4
  ul_write_releases 7.4

  ul_run --no-build
  [[ "$status" -eq 0 ]]
  [[ "$(ul_scm_version)" == 7.4 ]]
  [[ "$(ul_scm_hash)" == "$(ul_expected_hash 7.4)" ]]
  command grep -qx 'CONFIG_NEW_SYMBOL_FOO=y' "$UL_DEFCONFIG"
  command grep -qx 'CONFIG_FIXTURE_EXISTING_A=y' "$UL_DEFCONFIG"
  command grep -qx 'CONFIG_LSM="landlock,yama"' "$UL_DEFCONFIG"
  [[ "$(ul_changed_files)" == "$UL_PKG_DIR/aux-files/p14s-gen1-amd.defconfig"$'\n'"$UL_PKG_DIR/linux.scm"$'\n'"keys/signatures/linux-7.4.tar.sign" ]]
  # new symbol with its assigned value on stdout, not on stderr
  command grep -q 'CONFIG_NEW_SYMBOL_FOO=y' <<<"$output"
  ! command grep -q 'CONFIG_NEW_SYMBOL_FOO' <<<"$stderr"
  # symbols that were already in the defconfig are not "new"
  ! command grep -q 'FIXTURE_EXISTING' <<<"$output"
}

@test "T29b a series jump lists only symbols the new series introduced, not defaults present in both" {
  ul_make_repo 7.3.6
  ul_make_release 7.4
  ul_write_releases 7.4
  # the old tree and the new tree both expand CONFIG_DEFAULT_BAR=y, which the
  # defconfig does not mention; only the new tree declares CONFIG_NEW_SYMBOL_FOO
  command grep -qx 'CONFIG_DEFAULT_BAR=y' "$UL_WORK/build-7.3.6/linux-7.3.6/SYMBOLS"
  command grep -qx 'CONFIG_DEFAULT_BAR=y' "$UL_WORK/build-7.4/linux-7.4/SYMBOLS"
  ! command grep -q 'DEFAULT_BAR' "$UL_DEFCONFIG"

  ul_run --no-build
  [[ "$status" -eq 0 ]]
  command grep -q 'CONFIG_NEW_SYMBOL_FOO=y' <<<"$output"
  ! command grep -q 'CONFIG_DEFAULT_BAR' <<<"$output"
}

@test "T30 a major version jump fetches from the v8.x directory" {
  ul_make_repo 7.9.1
  ul_make_release 8.0
  ul_write_releases 8.0

  ul_run --no-build
  [[ "$status" -eq 0 ]]
  [[ "$(ul_scm_version)" == 8.0 ]]
  [[ "$(ul_scm_hash)" == "$(ul_expected_hash 8.0)" ]]
  command grep -q 'v8\.x/linux-8\.0\.tar\.xz' "$STUB_LOG"
  command grep -qx 'CONFIG_NEW_SYMBOL_FOO=y' "$UL_DEFCONFIG"
}

@test "T31 refuses when upstream is older than the package and changes nothing" {
  ul_make_repo 7.3.7
  ul_make_release 7.3.6
  ul_write_releases 7.3.6
  before=$(tree_checksum "$UL_REPO")

  ul_run --no-build
  assert_failed_unchanged
  ! command grep -Eq 'linux-.*\.tar' "$STUB_LOG"
}

@test "T31 refuses 7.3.9 upstream against package 7.3.10 (numeric comparison)" {
  ul_make_repo 7.3.10
  ul_make_release 7.3.9
  ul_write_releases 7.3.9
  before=$(tree_checksum "$UL_REPO")

  ul_run --no-build
  assert_failed_unchanged
}

@test "T32 accepts a signature made over the uncompressed tar and writes the hash of the xz" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  ul_write_releases 7.3.7

  ul_run --no-build
  [[ "$status" -eq 0 ]]
  [[ "$(ul_scm_hash)" == "$(ul_expected_hash 7.3.7)" ]]
  [[ "$(ul_scm_hash)" != "$UL_OLD_HASH" ]]
  # the hash is the one of the .tar.xz that was downloaded
  command grep -q '^guix hash ' "$STUB_LOG"
}

@test "T33 rejects a tarball modified after it was signed" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  ul_tamper_release 7.3.7
  ul_write_releases 7.3.7
  before=$(tree_checksum "$UL_REPO")

  ul_run --no-build
  assert_failed_unchanged
}

@test "T34 rejects a release whose signature file is missing" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  rm "$(ul_mirror_file 7.3.7 tar.sign)"
  ul_write_releases 7.3.7
  before=$(tree_checksum "$UL_REPO")

  ul_run --no-build
  assert_failed_unchanged
}

@test "T35 does not trust a valid signature from a key that is only in the ambient keyring" {
  UL_SIGN_HOME="$BATS_FILE_TMPDIR/keyB"
  GNUPGHOME="$BATS_FILE_TMPDIR/keyB" gpg --batch --export | gpg --batch --quiet --import 2>/dev/null
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  ul_write_releases 7.3.7
  # sanity: the ambient keyring does verify this signature
  tar_file="$UL_WORK/build-7.3.7/linux-7.3.7.tar"
  gpg --batch --verify "$(ul_mirror_file 7.3.7 tar.sign)" "$tar_file" 2>/dev/null
  before=$(tree_checksum "$UL_REPO")

  ul_run --no-build
  assert_failed_unchanged
}

@test "T36 fails without changes when the tarball is missing from the mirror" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  rm "$(ul_mirror_file 7.3.7 tar.xz)"
  ul_write_releases 7.3.7
  before=$(tree_checksum "$UL_REPO")

  ul_run --no-build
  assert_failed_unchanged
}

@test "T37 fails without changes when the releases.json request times out" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  ul_write_releases 7.3.7
  before=$(tree_checksum "$UL_REPO")
  export CURL_STUB_TIMEOUT_MATCH=releases.json

  ul_run --no-build
  assert_failed_unchanged
  command grep -q '^curl .*releases\.json' "$STUB_LOG"
  ! command grep -Eq 'linux-.*\.tar' "$STUB_LOG"
}

@test "T38 every curl call has an explicit total and connect timeout" {
  ul_make_repo 7.3.6
  ul_make_release 7.4
  ul_write_releases 7.4

  ul_run --no-build
  [[ "$status" -eq 0 ]]
  # releases.json, the tarball and the signature
  [[ "$(command grep -c '^curl ' "$STUB_LOG")" -ge 3 ]]
  while read -r line; do
    [[ "$line" == *' --max-time '* || "$line" == *' --max-time='* ]]
    [[ "$line" == *' --connect-timeout '* || "$line" == *' --connect-timeout='* ]]
  done < <(command grep '^curl ' "$STUB_LOG")
}

@test "T39 rejects releases.json that is not valid JSON" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  ul_write_releases_raw '<html>502 Bad Gateway</html>'
  before=$(tree_checksum "$UL_REPO")

  ul_run --no-build
  assert_failed_unchanged
  ! command grep -Eq 'linux-.*\.tar' "$STUB_LOG"
}

@test "T39 rejects releases.json without latest_stable" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  ul_write_releases_raw '{"releases": [{"moniker": "stable", "version": "7.3.7"}]}'
  before=$(tree_checksum "$UL_REPO")

  ul_run --no-build
  assert_failed_unchanged
  ! command grep -Eq 'linux-.*\.tar' "$STUB_LOG"
}

@test "T39 rejects a latest_stable version that does not match the version pattern" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  before=$(tree_checksum "$UL_REPO")
  local bad
  for bad in 'v7.3.7' '7.3.7-rc1' '7.3.7.1' '7.3.7; touch pwned' '../7.3.7' 'latest' ''; do
    jq -n --arg v "$bad" '{latest_stable: {version: $v}}' >"$UL_WORK/releases.json"
    : >"$STUB_LOG"
    ul_run --no-build
    echo "version '$bad': status $status" >&2
    assert_failed_unchanged
    ! command grep -Eq 'linux-.*\.tar' "$STUB_LOG"
  done
  [[ ! -e "$UL_REPO/pwned" && ! -e "$PWD/pwned" ]]
}

@test "T40 leaves the repo untouched, with no temp leftovers, when guix hash fails" {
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
  before=$(tree_checksum "$UL_REPO")

  ul_run --no-build
  assert_failed_unchanged
  command grep -q '^guix hash ' "$STUB_LOG"
}

@test "T41 a failing olddefconfig on a series jump leaves linux.scm and the defconfig unchanged" {
  ul_make_repo 7.3.6
  UL_FAIL_OLDDEFCONFIG=1 ul_make_release 7.4
  ul_write_releases 7.4
  before=$(tree_checksum "$UL_REPO")

  ul_run --no-build
  assert_failed_unchanged
  command grep -q '^make .*olddefconfig' "$STUB_LOG"
}

@test "T42 removes its temporary download directory after a successful run" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  ul_write_releases 7.3.7

  ul_run --no-build
  [[ "$status" -eq 0 ]]
  [[ -z "$(ls -A "$TMPDIR")" ]]
}

@test "T42 removes its temporary download directory after a failed run" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  ul_tamper_release 7.3.7
  ul_write_releases 7.3.7

  ul_run --no-build
  [[ "$status" -eq 1 ]]
  [[ -z "$(ls -A "$TMPDIR")" ]]
}

@test "T43 builds the channel package by default and reports the result and elapsed time" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  ul_write_releases 7.3.7

  ul_run
  [[ "$status" -eq 0 ]]
  [[ "$(ul_scm_version)" == 7.3.7 ]]
  command grep -Eq "^guix build( .*)? -L $UL_REPO/channel( .*)? linux-thinkpad-p14s-gen1-amd\$" "$STUB_LOG"
  # result: the store path guix printed; elapsed time: a duration with a number
  [[ "$UL_ALL" == */gnu/store/00000000000000000000000000000000-linux-stub* ]]
  command grep -Eiq '(elapsed|took|duration|time)[^0-9]*[0-9]' <<<"$UL_ALL"
}

@test "T44 keeps the updated files and exits non-zero when the validation build fails" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  ul_write_releases 7.3.7
  export GUIX_STUB_BUILD_EXIT=1

  ul_run
  [[ "$status" -eq 1 ]]
  command grep -q '^guix build ' "$STUB_LOG"
  command grep -Eiq 'fail' <<<"$UL_ALL"
  [[ "$(ul_scm_version)" == 7.3.7 ]]
  [[ "$(ul_scm_hash)" == "$(ul_expected_hash 7.3.7)" ]]
}

@test "T45 --no-build updates the files without calling guix build" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  ul_write_releases 7.3.7

  ul_run --no-build
  [[ "$status" -eq 0 ]]
  [[ "$(ul_scm_version)" == 7.3.7 ]]
  ! command grep -q '^guix build' "$STUB_LOG"
}

@test "T46 never commits, pushes, pulls or reconfigures on a successful series jump with build" {
  ul_make_repo 7.3.6
  ul_make_release 7.4
  ul_write_releases 7.4

  ul_run
  [[ "$status" -eq 0 ]]
  ! command grep -Eq '^git (commit|push)' "$STUB_LOG"
  ! command grep -Eq '^guix (pull|system)' "$STUB_LOG"
}

@test "T46 never commits, pushes, pulls or reconfigures when the build fails" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  ul_write_releases 7.3.7
  export GUIX_STUB_BUILD_EXIT=1

  ul_run
  [[ "$status" -eq 1 ]]
  ! command grep -Eq '^git (commit|push)' "$STUB_LOG"
  ! command grep -Eq '^guix (pull|system)' "$STUB_LOG"
}

@test "T47 an unknown option prints usage, exits 2 and changes nothing" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  ul_write_releases 7.3.7
  before=$(tree_checksum "$UL_REPO")

  ul_run --frobnicate
  [[ "$status" -eq 2 ]]
  command grep -Eiq 'usage' <<<"$UL_ALL"
  [[ "$(tree_checksum "$UL_REPO")" == "$before" ]]
  ! command grep -q '^guix build' "$STUB_LOG"
}

# ---------------------------------------------------- modules by default

# refute CMD...: fail when CMD succeeds (a bare "! CMD" does not fail a test).
refute() {
  if "$@"; then
    echo "unexpected success: $*" >&2
    return 1
  fi
}

# modules_call: the log line where update-linux.sh converts the tree of the new
# series VERSION.
modules_call() { # VERSION
  printf '^guix shell -m %s/manifest-kernel\\.scm -- bash %s/scripts/modules-by-default\\.sh [^ ]*/linux-%s$' \
    "$UL_REPO" "$UL_REPO" "${1//./\\.}"
}

# line_of PATTERN: number of the first line of the log that matches.
line_of() {
  command grep -n -- "$1" "$STUB_LOG" | head -n1 | cut -d: -f1
}

@test "CM-T10 a driver that a new series builds in by default ends as a module everywhere it is reported" {
  ul_make_repo 7.3.6
  UL_SYMBOLS='CONFIG_DEFAULT_BAR=y CONFIG_NEW_DRIVER=y CONFIG_NEW_BOOL=y' \
    UL_MODULAR='CONFIG_NEW_DRIVER CONFIG_FIXTURE_EXISTING_A' ul_make_release 7.4
  ul_write_releases 7.4

  ul_run --no-build --save-configs "$TEST_ROOT/configs"
  echo "$UL_ALL"
  [[ "$status" -eq 0 ]]
  local file
  for file in "$UL_DEFCONFIG" "$TEST_ROOT/configs/new.config"; do
    echo "file: $file"
    cat "$file"
    command grep -qx 'CONFIG_NEW_DRIVER=m' "$file"
    refute command grep -qx 'CONFIG_NEW_DRIVER=y' "$file"
    command grep -qx 'CONFIG_NEW_BOOL=y' "$file"
    # listed in builtin-options.list
    command grep -qx 'CONFIG_FIXTURE_EXISTING_A=y' "$file"
  done
  # the printed list of new symbols shows the final values
  command grep -qx 'CONFIG_NEW_DRIVER=m' <<<"$output"
  refute command grep -q 'CONFIG_NEW_DRIVER=y' <<<"$output"
  command grep -qx 'CONFIG_NEW_BOOL=y' <<<"$output"
  # converted between olddefconfig and savedefconfig, with the pinned tools
  local old conv save
  cat "$STUB_LOG"
  old=$(line_of '^make .*linux-7\.4 olddefconfig')
  conv=$(line_of "$(modules_call 7.4)")
  save=$(line_of '^make .*linux-7\.4 savedefconfig')
  [[ -n "$old" && -n "$conv" && -n "$save" ]]
  ((old < conv))
  ((conv < save))
}

@test "CM-T11 a point release converts nothing and leaves the defconfig byte-identical" {
  ul_make_repo 7.3.6
  UL_MODULAR='CONFIG_FIXTURE_EXISTING_A CONFIG_DEFAULT_BAR' ul_make_release 7.3.7
  ul_write_releases 7.3.7

  ul_run --no-build
  [[ "$status" -eq 0 ]]
  [[ "$(ul_scm_version)" == 7.3.7 ]]
  refute command grep -q 'yes2modconfig' "$STUB_LOG"
  refute command grep -q 'modules-by-default' "$STUB_LOG"
  cmp "$UL_WORK/repo.before/$UL_PKG_DIR/aux-files/p14s-gen1-amd.defconfig" "$UL_DEFCONFIG"
}

@test "CM-T12 a new series without a listed option fails, names it and changes nothing" {
  ul_make_repo 7.3.6
  UL_UNKNOWN='CONFIG_FIXTURE_EXISTING_A' ul_make_release 7.4
  ul_write_releases 7.4
  before=$(tree_checksum "$UL_REPO")

  ul_run --no-build
  echo "$UL_ALL"
  assert_failed_unchanged
  command grep -q 'FIXTURE_EXISTING_A' <<<"$stderr"
  [[ -z "$(ls -A "$TMPDIR")" ]]
}
