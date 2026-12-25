#!/usr/bin/env bats
# scripts/update-linux.sh --to VERSION and --save-configs DIR, and the refusal
# of a release served under another version. Same fixtures as update-linux.bats
# (tests/fixtures/update-linux/lib.bash).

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

# refute CMD...: fail when CMD succeeds (a bare "! cmd" does not fail a test).
refute() {
  if "$@"; then
    echo "expected to fail: $*" >&2
    return 1
  fi
}

# assert_unchanged STATUS: that exit status, the repository identical to
# $before and nothing left in TMPDIR.
assert_unchanged() {
  if [[ "$status" -ne "$1" ]]; then
    printf 'status %s, want %s\n%s\n' "$status" "$1" "$UL_ALL" >&2
    return 1
  fi
  [[ "$(tree_checksum "$UL_REPO")" == "$before" ]]
  [[ -z "$(ls -A "$TMPDIR")" ]]
}

assert_updated_to() { # VERSION
  if [[ "$status" -ne 0 ]]; then
    printf 'status %s\n%s\n' "$status" "$UL_ALL" >&2
    return 1
  fi
  [[ "$(ul_scm_version)" == "$1" ]]
  [[ "$(ul_scm_hash)" == "$(ul_expected_hash "$1")" ]]
  cmp "$UL_REPO/keys/signatures/linux-$1.tar.sign" "$(ul_mirror_file "$1" tar.sign)"
}

# serve_as REAL CLAIMED: publish the genuine, signed release REAL under the
# file names of CLAIMED, as a mirror could.
serve_as() {
  cp "$(ul_mirror_file "$1" tar.xz)" "$(ul_mirror_file "$2" tar.xz)"
  cp "$(ul_mirror_file "$1" tar.sign)" "$(ul_mirror_file "$2" tar.sign)"
}

# ---------------------------------------------------------------- --to

@test "CI-T345 --to takes the given version although latest_stable names another" {
  ul_make_repo 7.3.11
  ul_make_release 7.3.12
  ul_make_release 7.4
  ul_write_releases 7.4

  ul_run --to 7.3.12 --no-build
  assert_updated_to 7.3.12
  [[ "$(ul_changed_files)" == "$UL_PKG_DIR/linux.scm"$'\n'"keys/signatures/linux-7.3.12.tar.sign" ]]
  refute command grep -q 'releases\.json' "$STUB_LOG"
  refute command grep -q 'linux-7\.4\.' "$STUB_LOG"
}

@test "CI-T345 --to needs no release list and also builds by default" {
  ul_make_repo 7.3.11
  ul_make_release 7.3.12
  export UPDATE_LINUX_RELEASES_URL="file://$UL_WORK/no-such-file"

  ul_run --to 7.3.12
  assert_updated_to 7.3.12
  command grep -q '^guix build ' "$STUB_LOG"
  refute command grep -q 'no-such-file' "$STUB_LOG"
}

@test "CI-T345 --to takes a new series and regenerates the defconfig" {
  ul_make_repo 7.3.11
  ul_make_release 7.4.1
  ul_write_releases 7.3.12

  ul_run --no-build --to 7.4.1
  assert_updated_to 7.4.1
  command grep -qx 'CONFIG_NEW_SYMBOL_FOO=y' "$UL_DEFCONFIG"
  refute command grep -q 'releases\.json' "$STUB_LOG"
}

@test "CI-T346 --to the packaged version reports up to date and changes nothing" {
  local version
  for version in 7.3.11 7.4; do
    echo "version: $version" >&2
    rm -rf "${UL_REPO:?}"
    ul_make_repo "$version"
    ul_write_releases 7.5
    before=$(tree_checksum "$UL_REPO")
    : >"$STUB_LOG"

    ul_run --to "$version"
    assert_unchanged 0
    [[ "$UL_ALL" =~ [Aa]lready[[:space:]]up[[:space:]]to[[:space:]]date ]]
    refute command grep -q 'releases\.json' "$STUB_LOG"
    refute command grep -q '^guix build' "$STUB_LOG"
  done
}

@test "CI-T347 --to an older version is refused and changes nothing" {
  local pair current older
  for pair in '7.3.11 7.3.10' '7.3.10 7.3.9' '7.3.11 7.2.30' '7.4.1 7.4' '8.0 7.20.3'; do
    read -r current older <<<"$pair"
    echo "packaged $current, --to $older" >&2
    rm -rf "${UL_REPO:?}"
    ul_make_repo "$current"
    ul_make_release "$older"
    ul_write_releases 9.0
    before=$(tree_checksum "$UL_REPO")
    : >"$STUB_LOG"

    ul_run --to "$older" --no-build
    assert_unchanged 1
    [[ "$stderr" == *"$older"* && "$stderr" == *"$current"* ]]
    refute command grep -q 'releases\.json' "$STUB_LOG"
  done
}

# assert_usage_error ARGS...: exit 2 before anything is fetched or changed.
assert_usage_error() {
  printf 'args: %s\n' "${*@Q}" >&2
  : >"$STUB_LOG"
  ul_run "$@"
  assert_unchanged 2
  refute command grep -Eq '^(curl|guix|make) ' "$STUB_LOG"
}

@test "CI-T348 --to with anything but a version is a usage error and fetches nothing" {
  ul_make_repo 7.3.11
  ul_make_release 7.3.12
  ul_write_releases 7.3.12
  before=$(tree_checksum "$UL_REPO")

  local bad
  for bad in '7.4.1; touch pwned' '$(touch pwned)' '7.4.1$(touch pwned)' 'a[$(touch pwned)]' \
    '../7.4.1' $'7.4.1\n' $'7.4.1\n7.4.2' '7.4.1 ' ' 7.4.1' '7.4.1"/e' '7.4.1&' 'v7.4.1' \
    '07.4.1' '7.04.1' '0.4.1' '7.4.0' '7.4.1.1' '7' '7.4.1-rc1' 'latest' \
    '99999999999999999999.1.1' '10000.1.1' '7.10000' '7.4.10000' ''; do
    assert_usage_error --no-build --to "$bad"
  done
  [[ -z "$(find "${TEST_ROOT:?}" -name '*pwned*')" && ! -e "$PWD/pwned" ]]

  # control: the option exists and a version is accepted
  ul_run --no-build --to 7.3.12
  assert_updated_to 7.3.12
}

@test "CI-T348 --to without a value or given twice is a usage error and fetches nothing" {
  ul_make_repo 7.3.11
  ul_make_release 7.3.12
  ul_make_release 7.3.13
  ul_write_releases 7.3.13
  before=$(tree_checksum "$UL_REPO")

  assert_usage_error --to
  assert_usage_error --no-build --to
  assert_usage_error --to --no-build
  assert_usage_error --no-build --to 7.3.12 --to 7.3.13
  assert_usage_error --no-build --to 7.3.12 --to 7.3.12

  # control: the option exists and a version is accepted
  ul_run --no-build --to 7.3.12
  assert_updated_to 7.3.12
}

# ---------------------------------------------------------------- --save-configs

# trim_on_savedefconfig: make savedefconfig drop the default symbol, as the real
# one does, so that a full configuration differs from a defconfig.
trim_on_savedefconfig() {
  mkdir -p "$TEST_ROOT/mbin"
  cat >"$TEST_ROOT/mbin/make" <<EOS
#!/usr/bin/env bash
set -euo pipefail
"$UL_FIXTURE_DIR/bin/make" "\$@"
dir=.
args=("\$@")
for ((i = 0; i < \${#args[@]}; i++)); do
  case "\${args[i]}" in
    -C) dir=\${args[i + 1]} ;;
    -C*) dir=\${args[i]#-C} ;;
  esac
done
if [[ " \$* " == *" savedefconfig "* ]]; then
  sed -i '/^CONFIG_DEFAULT_BAR=/d' "\$dir/defconfig"
fi
EOS
  chmod +x "$TEST_ROOT/mbin/make"
  export PATH="$TEST_ROOT/mbin:$PATH"
}

# assert_saved_configs DIR: exactly old.config and new.config, both full.
assert_saved_configs() {
  [[ "$(ls -A "$1")" == "new.config"$'\n'"old.config" ]]
  # full: every line of the old defconfig and the defaults it does not list
  local config line
  for config in "$1/old.config" "$1/new.config"; do
    while IFS= read -r line; do
      [[ "$line" == CONFIG_* ]] || continue
      command grep -qxF "$line" "$config"
    done <"$UL_WORK/repo.before/$UL_PKG_DIR/aux-files/p14s-gen1-amd.defconfig"
    command grep -qx 'CONFIG_DEFAULT_BAR=y' "$config"
  done
  # old is the old series, new is the new one
  refute command grep -q 'CONFIG_NEW_SYMBOL_FOO' "$1/old.config"
  command grep -qx 'CONFIG_NEW_SYMBOL_FOO=y' "$1/new.config"
}

@test "CI-T349 a series change saves both full configurations" {
  trim_on_savedefconfig
  local configs
  for configs in "$TEST_ROOT/absent" "$TEST_ROOT/empty dir"; do
    echo "dir: $configs" >&2
    if [[ "$configs" == *empty* ]]; then mkdir "$configs"; fi
    rm -rf "${UL_REPO:?}"
    ul_make_repo 7.3.11
    ul_make_release 7.4.1

    ul_run --to 7.4.1 --save-configs "$configs" --no-build
    assert_updated_to 7.4.1
    assert_saved_configs "$configs"
    # the committed defconfig stays the minimal one
    refute command grep -q 'CONFIG_DEFAULT_BAR' "$UL_DEFCONFIG"
    [[ -z "$(ls -A "$TMPDIR")" ]]
  done
}

@test "CI-T349 a point release saves no configuration" {
  ul_make_repo 7.3.11
  ul_make_release 7.3.12
  mkdir "$TEST_ROOT/configs"

  ul_run --to 7.3.12 --save-configs "$TEST_ROOT/configs" --no-build
  assert_updated_to 7.3.12
  [[ -z "$(ls -A "$TEST_ROOT/configs")" ]]
}

@test "CI-T349 a directory that is not empty is refused and left alone" {
  ul_make_repo 7.3.11
  ul_make_release 7.4.1
  before=$(tree_checksum "$UL_REPO")
  local configs="$TEST_ROOT/configs" entry kept
  for entry in old.config .hidden; do
    echo "existing entry: $entry" >&2
    rm -rf "${configs:?}"
    mkdir "$configs"
    echo "keep me" >"$configs/$entry"
    kept=$(tree_checksum "$configs")

    ul_run --to 7.4.1 --save-configs "$configs" --no-build
    [[ "$status" -eq 1 || "$status" -eq 2 ]]
    assert_unchanged "$status"
    [[ "$(tree_checksum "$configs")" == "$kept" ]]
  done

  # control: the same run with an empty directory succeeds
  rm -rf "${configs:?}"
  mkdir "$configs"
  ul_run --to 7.4.1 --save-configs "$configs" --no-build
  assert_updated_to 7.4.1
}

# ---------------------------------------------------------------- wrong release

@test "CI-T350 --to refuses a genuine signed release served as a newer one" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.12
  ul_write_releases 7.3.12
  local real
  before=$(tree_checksum "$UL_REPO")
  # 7.3.1 is older than the package and its name a prefix of 7.3.12
  for real in 7.3.7 7.3.1 7.3.120; do
    echo "served as 7.3.12: $real" >&2
    ul_make_release "$real"
    cp "$(ul_mirror_file 7.3.12 tar.xz)" "$UL_WORK/genuine.xz"
    cp "$(ul_mirror_file 7.3.12 tar.sign)" "$UL_WORK/genuine.sign"
    serve_as "$real" 7.3.12
    : >"$STUB_LOG"

    ul_run --to 7.3.12 --no-build
    assert_unchanged 1
    command grep -q 'linux-7\.3\.12\.tar\.xz' "$STUB_LOG"
    cp "$UL_WORK/genuine.xz" "$(ul_mirror_file 7.3.12 tar.xz)"
    cp "$UL_WORK/genuine.sign" "$(ul_mirror_file 7.3.12 tar.sign)"
  done

  # control: the genuine 7.3.12 is accepted
  ul_run --to 7.3.12 --no-build
  assert_updated_to 7.3.12
}

@test "CI-T350 without --to a genuine signed release served as a newer one is refused" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  serve_as 7.3.7 7.3.12
  ul_write_releases 7.3.12
  before=$(tree_checksum "$UL_REPO")

  ul_run --no-build
  assert_unchanged 1
}

@test "CI-T350 a release of the packaged series served as a new series is refused" {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  serve_as 7.3.7 7.4.1
  before=$(tree_checksum "$UL_REPO")

  ul_run --to 7.4.1 --no-build
  assert_unchanged 1
}

# ---------------------------------------------------------------- failures with --to

@test "CI-T351 --to with a tarball changed after signing is refused without leftovers" {
  ul_make_repo 7.3.11
  ul_make_release 7.3.12
  ul_tamper_release 7.3.12
  before=$(tree_checksum "$UL_REPO")

  ul_run --to 7.3.12 --no-build
  assert_unchanged 1
  [[ "$stderr" =~ [Ss]ignature ]]
}

@test "CI-T351 --to a version the mirror does not have fails without leftovers" {
  local ext
  for ext in tar.xz tar.sign; do
    echo "missing: $ext" >&2
    rm -rf "${UL_REPO:?}"
    ul_make_repo 7.3.11
    ul_make_release 7.3.12
    rm -f "$(ul_mirror_file 7.3.12 "$ext")"
    before=$(tree_checksum "$UL_REPO")

    ul_run --to 7.3.12 --no-build
    assert_unchanged 1
    [[ "$stderr" == *"linux-7.3.12.$ext"* ]]
  done
}
