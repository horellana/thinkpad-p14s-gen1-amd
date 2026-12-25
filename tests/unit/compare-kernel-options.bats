#!/usr/bin/env bats
# scripts/compare-kernel-options.sh OLD NEW ACCEPTED_FILE DEFCONFIG: the options
# a new kernel series loses.  OLD is tests/fixtures/kernel-update/options/
# old.config, NEW is derived from it in each test, and before.defconfig sets
# every option of OLD except the INTERNAL ones.

# status and output are set by run in the helpers of the same test.
# shellcheck disable=SC2030,SC2031

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  common_setup
  FIX="$REPO_ROOT/tests/fixtures/kernel-update/options"
  COMPARE="$REPO_ROOT/scripts/compare-kernel-options.sh"
  OLD="$TEST_ROOT/old.config"
  NEW="$TEST_ROOT/new.config"
  DEF="$TEST_ROOT/before.defconfig"
  ACCEPTED="$TEST_ROOT/accepted.txt"
  MISSING="$TEST_ROOT/no-such-file"
  cp "$FIX/old.config" "$OLD"
  cp "$FIX/old.config" "$NEW"
  cp "$FIX/before.defconfig" "$DEF"
  printf '# nothing accepted\n\n' >"$ACCEPTED"
}

teardown() {
  common_teardown
}

# compare [OLD [NEW [ACCEPTED [DEFCONFIG]]]]
compare() {
  run --separate-stderr "$COMPARE" "${1:-$OLD}" "${2:-$NEW}" "${3:-$ACCEPTED}" "${4:-$DEF}"
}

gone() { # NAME...: the option does not exist in NEW
  local name
  for name in "$@"; do
    sed -i "/^CONFIG_$name=/d" "$NEW"
  done
}

off() { # NAME...: the option exists in NEW but is not set
  local name
  for name in "$@"; do
    sed -i "s/^CONFIG_$name=.*/# CONFIG_$name is not set/" "$NEW"
  done
}

# assert_report STATUS LINE...: exit status and exactly these stdout lines, in
# any order between prefixes but sorted by option name within one prefix.
assert_report() {
  local want_status=$1 prefix
  shift
  echo "status=$status"
  echo "stdout: $output"
  echo "stderr: $stderr"
  [[ "$status" -eq "$want_status" ]]
  if (($# == 0)); then
    [[ -z "$output" ]]
    return 0
  fi
  [[ "$(sort <<<"$output")" == "$(printf '%s\n' "$@" | sort)" ]]
  for prefix in lost accepted other; do
    [[ "$(sed -n "s/^$prefix //p" <<<"$output")" == "$(sed -n "s/^$prefix //p" <<<"$output" | sort)" ]]
  done
}

assert_refused_input() {
  echo "status=$status"
  echo "stdout: $output"
  echo "stderr: $stderr"
  [[ "$status" -eq 1 ]]
  [[ -z "$output" ]]
  [[ -n "$stderr" ]]
}

@test "CI-T353 built-in and module options that disappear or are switched off are all named as lost" {
  gone BUILTIN_GONE MODULE_GONE
  off BUILTIN_OFF MODULE_OFF

  compare
  assert_report 3 \
    "lost CONFIG_BUILTIN_GONE gone" \
    "lost CONFIG_BUILTIN_OFF off" \
    "lost CONFIG_MODULE_GONE gone" \
    "lost CONFIG_MODULE_OFF off"
}

@test "CI-T354 options that change between built-in and module, new options and new values are not losses" {
  sed -i \
    -e 's/^CONFIG_BUILTIN_GONE=y/CONFIG_BUILTIN_GONE=m/' \
    -e 's/^CONFIG_MODULE_GONE=m/CONFIG_MODULE_GONE=y/' \
    -e 's/^CONFIG_CC_VERSION_TEXT=.*/CONFIG_CC_VERSION_TEXT="clang version 24.0.0"/' \
    -e 's/^CONFIG_CLANG_VERSION=.*/CONFIG_CLANG_VERSION=240000/' \
    -e 's/^CONFIG_PHYSICAL_ALIGN=.*/CONFIG_PHYSICAL_ALIGN=0x200000/' \
    -e '/^CONFIG_LSM=/d' \
    -e '/ALREADY_OFF/d' \
    "$NEW"
  printf 'CONFIG_BRAND_NEW=y\n# CONFIG_BRAND_NEW_OFF is not set\n' >>"$NEW"

  compare
  assert_report 0
}

@test "CI-T355 with accepted and other losses together only the unaccepted one is lost" {
  printf '# agreed\nCONFIG_VME_BUS\n\nCONFIG_ANDROID_BINDERFS\n' >"$ACCEPTED"
  gone VME_BUS ANDROID_BINDERFS BUILTIN_GONE INTERNAL_B
  off INTERNAL_A

  compare
  assert_report 3 \
    "accepted CONFIG_ANDROID_BINDERFS gone" \
    "accepted CONFIG_VME_BUS gone" \
    "lost CONFIG_BUILTIN_GONE gone" \
    "other CONFIG_INTERNAL_A off" \
    "other CONFIG_INTERNAL_B gone"
}

@test "CI-T355 losses that are all accepted let the series through" {
  printf 'CONFIG_VME_BUS\nCONFIG_ANDROID_BINDERFS\n' >"$ACCEPTED"
  gone VME_BUS
  off ANDROID_BINDERFS

  compare
  assert_report 0 \
    "accepted CONFIG_ANDROID_BINDERFS off" \
    "accepted CONFIG_VME_BUS gone"
}

@test "CI-T355 losses of options the defconfig does not set are printed and let the series through" {
  # INTERNAL_A is "is not set" in the defconfig and INTERNAL_B is absent from it
  gone INTERNAL_A
  off INTERNAL_B

  compare
  assert_report 0 \
    "other CONFIG_INTERNAL_A gone" \
    "other CONFIG_INTERNAL_B off"
}

@test "CI-T356 a renamed option is lost" {
  sed -i 's/^CONFIG_BUILTIN_GONE=y/CONFIG_BUILTIN_GONE_V2=y/' "$NEW"

  compare
  assert_report 3 "lost CONFIG_BUILTIN_GONE gone"
}

@test "CI-T357 an old or new configuration that is missing, empty or has no options is refused" {
  compare
  assert_report 0

  : >"$TEST_ROOT/empty"
  printf '<html>\n502 Bad Gateway\n</html>\n' >"$TEST_ROOT/html"
  printf '#\n# Automatically generated file; DO NOT EDIT.\n#\n\n' >"$TEST_ROOT/comments"

  local file
  for file in "$MISSING" "$TEST_ROOT/empty" "$TEST_ROOT/html" "$TEST_ROOT/comments"; do
    echo "unusable: $file"
    compare "$file"
    assert_refused_input
    compare "$OLD" "$file"
    assert_refused_input
  done
}

@test "CI-T357 a defconfig that is missing, empty or has no options is refused" {
  gone BUILTIN_GONE
  compare
  assert_report 3 "lost CONFIG_BUILTIN_GONE gone"

  : >"$TEST_ROOT/empty"
  printf '# only a comment\n\n' >"$TEST_ROOT/comments"

  local file
  for file in "$MISSING" "$TEST_ROOT/empty" "$TEST_ROOT/comments"; do
    echo "unusable: $file"
    compare "$OLD" "$NEW" "$ACCEPTED" "$file"
    assert_refused_input
  done
}

@test "CI-T358 accepting an option does not accept another whose name contains it" {
  printf 'CONFIG_ANDROID_BINDER_IPC\n' >"$ACCEPTED"
  gone ANDROID_BINDER_IPC ANDROID_BINDER_IPC_RUST ANDROID_BINDERFS

  compare
  assert_report 3 \
    "accepted CONFIG_ANDROID_BINDER_IPC gone" \
    "lost CONFIG_ANDROID_BINDERFS gone" \
    "lost CONFIG_ANDROID_BINDER_IPC_RUST gone"
}

@test "CI-T358 accepting an option does not accept a shorter name it contains" {
  printf 'CONFIG_ANDROID_BINDER_IPC_RUST\n' >"$ACCEPTED"
  gone ANDROID_BINDER_IPC ANDROID_BINDER_IPC_RUST

  compare
  assert_report 3 \
    "accepted CONFIG_ANDROID_BINDER_IPC_RUST gone" \
    "lost CONFIG_ANDROID_BINDER_IPC gone"
}

@test "CI-T358 a missing or malformed list of accepted losses is refused" {
  printf '# fine\nCONFIG_VME_BUS\n' >"$ACCEPTED"
  compare
  assert_report 0

  compare "$OLD" "$NEW" "$MISSING"
  assert_refused_input

  local line
  for line in 'VME_BUS' 'CONFIG_VME_BUS=y' 'CONFIG_VME_BUS CONFIG_ANDROID_BINDERFS' \
    'CONFIG_*' 'CONFIG_ANDROID.*' 'CONFIG_'; do
    echo "line: $line"
    printf 'CONFIG_VME_BUS\n%s\n' "$line" >"$ACCEPTED"
    compare
    assert_refused_input
  done
}

# assert_list_usable FILE: the three committed entries are there, and every line
# is a comment, blank or one option.
assert_list_usable() {
  local name
  run command grep -vE '^([[:space:]]*(#.*)?|CONFIG_[A-Za-z0-9_]+)$' "$1"
  [[ "$status" -eq 1 ]] || { echo "malformed in $1: $output"; return 1; }
  for name in ANDROID_BINDER_IPC ANDROID_BINDERFS VME_BUS; do
    command grep -qx "CONFIG_$name" "$1" || { echo "no CONFIG_$name in $1"; return 1; }
  done
}

@test "CI-T359 the committed list accepts the two Binder options and VME_BUS, and may gain entries" {
  local list="$REPO_ROOT/ci/accepted-lost-options.txt"
  [[ -f "$list" ]]
  assert_list_usable "$list"
  gone ANDROID_BINDER_IPC ANDROID_BINDERFS VME_BUS

  cp "$list" "$ACCEPTED"
  compare
  assert_report 0 \
    "accepted CONFIG_ANDROID_BINDERFS gone" \
    "accepted CONFIG_ANDROID_BINDER_IPC gone" \
    "accepted CONFIG_VME_BUS gone"

  # an entry added as the file says, for a later series
  printf '\n# Not used here.\nCONFIG_BUILTIN_GONE\n' >>"$ACCEPTED"
  assert_list_usable "$ACCEPTED"
  gone BUILTIN_GONE
  compare
  assert_report 0 \
    "accepted CONFIG_ANDROID_BINDERFS gone" \
    "accepted CONFIG_ANDROID_BINDER_IPC gone" \
    "accepted CONFIG_BUILTIN_GONE gone" \
    "accepted CONFIG_VME_BUS gone"
}
