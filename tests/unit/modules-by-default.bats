#!/usr/bin/env bats
# scripts/modules-by-default.sh against the model make of
# tests/fixtures/update-linux/bin: everything that can be a module becomes one,
# except the options of builtin-options.list.

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  common_setup
  export STUB_LOG="$TEST_ROOT/stub.log"
  : >"$STUB_LOG"
  export PATH="$REPO_ROOT/tests/fixtures/update-linux/bin:$PATH"
  REPO="$TEST_ROOT/repo"
  TREE="$TEST_ROOT/tree"
  SCRIPT="$REPO/scripts/modules-by-default.sh"
  LIST="$REPO/builtin-options.list"
  mkdir -p "$REPO" "$TREE"
  copy_repo_tree "$REPO" scripts/modules-by-default.sh
}

teardown() {
  common_teardown
}

# refute CMD...: fail when CMD succeeds (a bare "! CMD" does not fail a test).
refute() {
  if "$@"; then
    echo "unexpected success: $*" >&2
    return 1
  fi
}

# The tests that expect a failure must not pass because there is no script.
require_script() {
  [[ -f "$SCRIPT" ]] || { echo "scripts/modules-by-default.sh does not exist" >&2; return 1; }
}

# options NAME...: the arguments as CONFIG_ lines.
options() {
  printf 'CONFIG_%s\n' "$@"
}

convert() {
  run --separate-stderr bash "$SCRIPT" "$TREE"
  echo "status=$status"
  echo "stdout: $output"
  echo "stderr: $stderr"
}

# assert_line LINE: the converted .config holds exactly this line.
assert_line() {
  command grep -qxF -- "$1" "$TREE/.config" || {
    echo "missing line: $1" >&2
    cat "$TREE/.config" >&2
    return 1
  }
}

make_tree() {
  options UNLISTED_DRV=y LISTED_Y=y LISTED_M=m ALREADY_M=m PARENT=y CHILD=y \
    OTHER_PARENT=y OTHER_CHILD=y BOOLEAN=y 'LSM="landlock,yama"' NUMBER=64 LISTED_LAST=m \
    >"$TREE/.config"
  printf '# CONFIG_LISTED_UNSET is not set\n# CONFIG_OFF is not set\n' >>"$TREE/.config"
  options UNLISTED_DRV LISTED_Y LISTED_M LISTED_UNSET LISTED_ABSENT LISTED_LAST \
    ALREADY_M PARENT OTHER_PARENT OFF >"$TREE/MODULAR"
  printf 'CONFIG_CHILD CONFIG_PARENT\nCONFIG_OTHER_CHILD CONFIG_OTHER_PARENT\n' >"$TREE/CHILDREN"
  # comments, blank lines and no newline after the last entry
  printf '%s\n' '# needed early' '' 'LISTED_Y boot' 'LISTED_M boot' '   ' \
    'LISTED_UNSET opens the root file system' '# another comment' \
    'LISTED_ABSENT console' 'PARENT has a sub-option' >"$LIST"
  printf 'LISTED_LAST the last entry counts' >>"$LIST"
}

@test "CM-T1 everything that can be a module becomes one, except the listed options" {
  require_script
  make_tree
  convert
  [[ "$status" -eq 0 ]]

  assert_line 'CONFIG_UNLISTED_DRV=m'
  local name
  for name in LISTED_Y LISTED_M LISTED_UNSET LISTED_ABSENT LISTED_LAST PARENT; do
    assert_line "CONFIG_$name=y"
    [[ "$(command grep -Ec "^(# )?CONFIG_${name}[= ]" "$TREE/.config")" -eq 1 ]]
  done
  # a sub-option of a listed parent survives; one of a module does not exist
  assert_line 'CONFIG_CHILD=y'
  assert_line 'CONFIG_OTHER_PARENT=m'
  refute command grep -q 'CONFIG_OTHER_CHILD' "$TREE/.config"
  assert_line 'CONFIG_BOOLEAN=y'
  assert_line 'CONFIG_LSM="landlock,yama"'
  assert_line 'CONFIG_NUMBER=64'
  assert_line 'CONFIG_ALREADY_M=m'
  assert_line '# CONFIG_OFF is not set'
}

@test "CM-T1 converting a converted configuration changes nothing" {
  require_script
  make_tree
  convert
  [[ "$status" -eq 0 ]]
  sort "$TREE/.config" >"$TEST_ROOT/first"

  convert
  [[ "$status" -eq 0 ]]
  diff "$TEST_ROOT/first" <(sort "$TREE/.config")
}

@test "CM-T2 listed options that do not end built in fail the run and are named" {
  require_script
  options GOOD_OPTION=y CANNOT_BE_Y=m >"$TREE/.config"
  options GOOD_OPTION CANNOT_BE_Y >"$TREE/MODULAR"
  options NOT_IN_TREE >"$TREE/UNKNOWN"
  options CANNOT_BE_Y >"$TREE/MODULE_ONLY"
  printf '%s\n' 'NOT_IN_TREE gone upstream' 'CANNOT_BE_Y depends on a module' \
    'GOOD_OPTION fine' >"$LIST"

  convert
  [[ "$status" -ne 0 ]]
  [[ "$stderr" == *NOT_IN_TREE* ]]
  [[ "$stderr" == *CANNOT_BE_Y* ]]
  [[ "$stderr" != *GOOD_OPTION* ]]
}

@test "CM-T3 a missing list, a malformed line or a line without a reason stops before any make" {
  require_script
  options EXT4_FS=m >"$TREE/.config"
  options EXT4_FS >"$TREE/MODULAR"
  cp "$TREE/.config" "$TEST_ROOT/config.before"

  local bad word
  for bad in 'EXT4_FS' $'EXT4_FS  \t ' 'CONFIG_EXT4_FS reason' 'EXT4_FS=y reason' \
    'ext4_fs reason'; do
    printf 'bad line: [%s]\n' "$bad"
    printf '# comment\nGOOD_OPTION reason\n%s\n' "$bad" >"$LIST"
    convert
    [[ "$status" -ne 0 ]]
    # the line is identified by its number or its first word
    read -r word _ <<<"$bad"
    [[ "$stderr" == *"$word"* ]] || command grep -Eq '(line *|:)3([^0-9]|$)' <<<"$stderr"
    refute command grep -q '^make' "$STUB_LOG"
    cmp "$TREE/.config" "$TEST_ROOT/config.before"
  done

  echo "missing list"
  rm "${LIST:?}"
  convert
  [[ "$status" -ne 0 ]]
  [[ "$stderr" == *builtin-options.list* ]]
  refute command grep -q '^make' "$STUB_LOG"
  cmp "$TREE/.config" "$TEST_ROOT/config.before"

  # control: the corrected list passes
  printf '# comment\nEXT4_FS reason\n' >"$LIST"
  convert
  [[ "$status" -eq 0 ]]
  assert_line 'CONFIG_EXT4_FS=y'
}

# failing_tree [FAIL_FILE]: a fresh tree, in which that make step fails.
failing_tree() {
  TREE="$TEST_ROOT/tree-${1:-ok}"
  mkdir -p "$TREE"
  options LISTED=y >"$TREE/.config"
  options LISTED >"$TREE/MODULAR"
  if [[ -n "${1:-}" ]]; then : >"$TREE/$1"; fi
}

@test "CM-T4 a failing make step fails the run and leaves no temporary files" {
  require_script
  printf 'LISTED reason\n' >"$LIST"
  local fail
  for fail in FAIL_OLDDEFCONFIG FAIL_YES2MODCONFIG FAIL_FINAL_OLDDEFCONFIG; do
    echo "$fail"
    failing_tree "$fail"
    : >"$STUB_LOG"
    convert
    [[ "$status" -ne 0 ]]
    command grep -q '^make ' "$STUB_LOG"
    [[ -z "$(ls -A "$TMPDIR")" ]]
  done

  # control: without a failing step the same configuration converts
  failing_tree
  convert
  [[ "$status" -eq 0 ]]
  [[ -z "$(ls -A "$TMPDIR")" ]]
}

@test "CM-T4 without a source directory or a configuration in it no make runs" {
  require_script
  printf 'LISTED reason\n' >"$LIST"

  run --separate-stderr bash "$SCRIPT"
  echo "status=$status stderr: $stderr"
  [[ "$status" -ne 0 ]]
  [[ -n "$stderr" ]]

  convert
  [[ "$status" -ne 0 ]]
  [[ -n "$stderr" ]]

  refute command grep -q '^make' "$STUB_LOG"
  [[ ! -e "$TREE/.config" ]]
}

@test "CM-T5 the committed list is well formed and keeps the root file system and its encryption built in" {
  require_script
  [[ -f "$REPO_ROOT/builtin-options.list" ]]
  cp "$REPO_ROOT/builtin-options.list" "$LIST"
  options EXT4_FS=m CRYPTO_XTS=m >"$TREE/.config"
  options EXT4_FS CRYPTO_XTS >"$TREE/MODULAR"

  convert
  [[ "$status" -eq 0 ]]
  command grep -Eq '^EXT4_FS[[:space:]]+[^[:space:]]' "$LIST"
  command grep -Eq '^CRYPTO_XTS[[:space:]]+[^[:space:]]' "$LIST"
  assert_line 'CONFIG_EXT4_FS=y'
  assert_line 'CONFIG_CRYPTO_XTS=y'
}
