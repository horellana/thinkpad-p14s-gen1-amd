#!/usr/bin/env bats
# scripts/lib/kernel-release.sh: kernel_release <linux.scm> prints the kernel
# release string the built kernel reports (<X.Y.Z>-p14s-gen1-amd).

setup() {
  load ../helpers/common
  common_setup
  LIB="$REPO_ROOT/scripts/lib/kernel-release.sh"
  # A missing library must not make the exit-1 cases pass by accident.
  [[ -f "$LIB" ]]
}

teardown() {
  common_teardown
}

# run_release VERSION-LINE: write a linux.scm with the given line, call the function.
run_release() {
  printf '(define-module (x))\n%s\n(define foo 1)\n' "$1" >"$TEST_ROOT/linux.scm"
  run --separate-stderr bash -c 'source "$1" && kernel_release "$2"' _ "$LIB" "$TEST_ROOT/linux.scm"
}

@test "a three-part version maps to its release with the channel suffix" {
  run_release '(define %linux-version "7.3.6")'
  [[ "$status" -eq 0 ]]
  [[ "$output" == "7.3.6-p14s-gen1-amd" ]]
}

@test "a two-part kernel.org version gets a .0 patch level" {
  run_release '(define %linux-version "7.4")'
  [[ "$status" -eq 0 ]]
  [[ "$output" == "7.4.0-p14s-gen1-amd" ]]
}

@test "the real channel linux.scm yields a release ending in the channel suffix" {
  run --separate-stderr bash -c 'source "$1" && kernel_release "$2"' _ "$LIB" \
    "$REPO_ROOT/channel/thinkpad-p14s-gen1-amd/packages/linux.scm"
  [[ "$status" -eq 0 ]]
  [[ "$output" =~ ^[0-9]+\.[0-9]+\.[0-9]+-p14s-gen1-amd$ ]]
}

@test "a linux.scm without a %linux-version define exits 1 with no output" {
  run_release '(define %other "7.3.6")'
  [[ "$status" -eq 1 ]]
  [[ -z "$output" ]]
}

@test "a malformed version exits 1 with no output" {
  for bad in '(define %linux-version "")' '(define %linux-version "abc")' \
    '(define %linux-version "7")' '(define %linux-version "7.3.6.1")' \
    '(define %linux-version "7.3.6-rc1")' '(define %linux-version 7.3.6)'; do
    run_release "$bad"
    [[ "$status" -eq 1 ]] || { echo "accepted: $bad"; return 1; }
    [[ -z "$output" ]] || { echo "output for: $bad"; return 1; }
  done
}

@test "two %linux-version defines are ambiguous and exit 1 with no output" {
  run_release $'(define %linux-version "7.3.6")\n(define %linux-version "7.4")'
  [[ "$status" -eq 1 ]]
  [[ -z "$output" ]]
}

@test "a missing linux.scm exits 1 with no output" {
  run --separate-stderr bash -c 'source "$1" && kernel_release "$2"' _ "$LIB" "$TEST_ROOT/nope.scm"
  [[ "$status" -eq 1 ]]
  [[ -z "$output" ]]
}
