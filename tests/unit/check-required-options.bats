#!/usr/bin/env bats
# Behaviour of the required-options checker (interface B of the test plan):
#   bash check-required-options.sh <required-options.txt> <.config>
# Exit 0: all match, 1: mismatches (one stderr line each), 2: usage/format error.

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  common_setup
  CHECKER="$REPO_ROOT/channel/thinkpad-p14s-gen1-amd/packages/aux-files/check-required-options.sh"
  FIX="$REPO_ROOT/tests/fixtures/required-options"
  LIST="$TEST_ROOT/required.txt"
  CONFIG="$TEST_ROOT/.config"
}

teardown() {
  common_teardown
}

# check: run the checker on $LIST and $CONFIG, keeping stderr apart.
check() {
  run --separate-stderr bash "$CHECKER" "$LIST" "$CONFIG"
}

@test "checker accepts a .config that has every required option with its value" {
  cp "$FIX/sample.list" "$LIST"
  cp "$FIX/sample.config" "$CONFIG"
  check
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
}

@test "checker exits 1 and names a required =y option that is absent" {
  printf 'CONFIG_EXT4_FS=y\nCONFIG_BLK_DEV_NVME=y\n' >"$LIST"
  printf 'CONFIG_EXT4_FS=y\n' >"$CONFIG"
  check
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"missing required option: CONFIG_BLK_DEV_NVME (expected y, found unset)"* ]]
}

@test "checker fails when a required =y option is explicitly not set" {
  printf 'CONFIG_DM_CRYPT=y\n' >"$LIST"
  printf '# CONFIG_DM_CRYPT is not set\n' >"$CONFIG"
  check
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"CONFIG_DM_CRYPT"* ]]
  [[ "$stderr" == *"expected y"* ]]
}

@test "checker treats =m as different from a required =y" {
  printf 'CONFIG_EXT4_FS=y\n' >"$LIST"
  printf 'CONFIG_EXT4_FS=m\n' >"$CONFIG"
  check
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"missing required option: CONFIG_EXT4_FS (expected y, found m)"* ]]
}

@test "checker treats =y as different from a required =m" {
  printf 'CONFIG_DRM_AMDGPU=m\n' >"$LIST"
  printf 'CONFIG_DRM_AMDGPU=y\n' >"$CONFIG"
  check
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"CONFIG_DRM_AMDGPU (expected m, found y)"* ]]
}

@test "checker reports every mismatch, not only the first" {
  printf 'CONFIG_A=y\nCONFIG_B=y\nCONFIG_C=y\nCONFIG_D=m\n' >"$LIST"
  printf 'CONFIG_A=m\nCONFIG_C=y\n' >"$CONFIG"
  check
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"CONFIG_A"* ]]
  [[ "$stderr" == *"CONFIG_B"* ]]
  [[ "$stderr" == *"CONFIG_D"* ]]
  [[ "$stderr" != *"CONFIG_C"* ]]
  [ "$(printf '%s\n' "$stderr" | command grep -c 'missing required option:')" -eq 3 ]
}

@test "checker compares string values exactly" {
  printf 'CONFIG_LSM="landlock,yama"\n' >"$LIST"
  printf 'CONFIG_LSM="landlock,yama"\n' >"$CONFIG"
  check
  [ "$status" -eq 0 ]
}

@test "checker rejects a string value with the same items in a different order" {
  printf 'CONFIG_LSM="landlock,yama"\n' >"$LIST"
  printf 'CONFIG_LSM="yama,landlock"\n' >"$CONFIG"
  check
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"CONFIG_LSM"* ]]
}

@test "checker rejects a string value that differs only by an extra item" {
  printf 'CONFIG_LSM="landlock,yama"\n' >"$LIST"
  printf 'CONFIG_LSM="landlock,yama,bpf"\n' >"$CONFIG"
  check
  [ "$status" -eq 1 ]
}

@test "checker accepts =n when the option is absent from the .config" {
  printf 'CONFIG_DRM_I915=n\n' >"$LIST"
  printf 'CONFIG_EXT4_FS=y\n' >"$CONFIG"
  check
  [ "$status" -eq 0 ]
}

@test "checker accepts =n when the .config says the option is not set" {
  printf 'CONFIG_DRM_I915=n\n' >"$LIST"
  printf '# CONFIG_DRM_I915 is not set\n' >"$CONFIG"
  check
  [ "$status" -eq 0 ]
}

@test "checker rejects =n when the option is built as a module" {
  printf 'CONFIG_DRM_I915=n\n' >"$LIST"
  printf 'CONFIG_DRM_I915=m\n' >"$CONFIG"
  check
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"CONFIG_DRM_I915"* ]]
  [[ "$stderr" == *"expected n"* ]]
}

@test "checker rejects =n when the option is built in" {
  printf 'CONFIG_DRM_XE=n\n' >"$LIST"
  printf 'CONFIG_DRM_XE=y\n' >"$CONFIG"
  check
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"CONFIG_DRM_XE"* ]]
}

@test "checker ignores comments and blank lines in the list" {
  cat >"$LIST" <<'LIST'
# a comment

CONFIG_EXT4_FS=y

# another comment
CONFIG_DM_CRYPT=m
LIST
  printf 'CONFIG_EXT4_FS=y\nCONFIG_DM_CRYPT=m\n' >"$CONFIG"
  check
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
}

@test "checker does not read a comment in the list as a requirement" {
  printf '# CONFIG_NEVER_NEEDED=y\nCONFIG_EXT4_FS=y\n' >"$LIST"
  printf 'CONFIG_EXT4_FS=y\n' >"$CONFIG"
  check
  [ "$status" -eq 0 ]
}

@test "checker exits 2 and names a malformed list line" {
  cp "$FIX/malformed.list" "$LIST"
  cp "$FIX/sample.config" "$CONFIG"
  check
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"this line is not an option"* ]]
}

@test "checker exits 2 for a list line with a lowercase option name" {
  printf 'CONFIG_EXT4_FS=y\nconfig_foo=y\n' >"$LIST"
  printf 'CONFIG_EXT4_FS=y\n' >"$CONFIG"
  check
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"config_foo=y"* ]]
}

@test "checker exits 2 when the .config file does not exist" {
  cp "$FIX/sample.list" "$LIST"
  check
  [ "$status" -eq 2 ]
}

@test "checker exits 2 when the list file does not exist" {
  cp "$FIX/sample.config" "$CONFIG"
  check
  [ "$status" -eq 2 ]
}

@test "checker exits 2 when the list is empty" {
  : >"$LIST"
  cp "$FIX/sample.config" "$CONFIG"
  check
  [ "$status" -eq 2 ]
}

@test "checker exits 2 when the list holds only comments" {
  printf '# nothing required\n\n' >"$LIST"
  cp "$FIX/sample.config" "$CONFIG"
  check
  [ "$status" -eq 2 ]
}

@test "checker exits 2 when called without arguments" {
  run --separate-stderr bash "$CHECKER"
  [ "$status" -eq 2 ]
}

@test "checker does not accept a longer option name that shares the prefix" {
  printf 'CONFIG_KVM=y\n' >"$LIST"
  cp "$FIX/prefix.config" "$CONFIG"
  check
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"CONFIG_KVM "* ]]
  [[ "$stderr" == *"found unset"* ]]
}

@test "checker does not treat a required =n option as satisfied by a longer name" {
  printf 'CONFIG_KVM_AMD=n\n' >"$LIST"
  printf 'CONFIG_KVM_AMD_SEV=y\n' >"$CONFIG"
  check
  [ "$status" -eq 0 ]
}
