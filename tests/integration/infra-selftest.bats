#!/usr/bin/env bats
# Integration sanity checks for the stubs: needs the system guix.

setup() {
  load ../helpers/common
  common_setup
  use_stubs
}

teardown() {
  common_teardown
}

@test "guix stub hash equals the real guix hash for the same file" {
  head -c 100000 /dev/urandom >"$TEST_ROOT/sample"
  stub=$(guix hash "$TEST_ROOT/sample")
  real=$(GUIX_STUB_REAL_HASH=1 guix hash "$TEST_ROOT/sample")
  [[ "$stub" =~ ^[0-9a-df-np-sv-z]{52}$ ]]
  [[ "$stub" == "$real" ]]
}
