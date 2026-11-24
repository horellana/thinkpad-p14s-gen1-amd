#!/usr/bin/env bats
# update-linux.sh with the real `guix hash` (needs the system guix; no network:
# the tarball comes from a file:// mirror built at test time).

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

@test "T48 the hash written to linux.scm is the real guix hash of the downloaded tarball, in nix-base32" {
  command -v guix >/dev/null || skip "system guix not found"
  export GUIX_STUB_REAL_HASH=1
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  ul_write_releases 7.3.7

  ul_run --no-build
  [[ "$status" -eq 0 ]]

  expected=$(guix hash "$(ul_mirror_file 7.3.7 tar.xz)")
  written=$(ul_scm_hash)
  [[ "$written" =~ ^[0-9a-df-np-sv-z]{52}$ ]]
  [[ "$written" == "$expected" ]]
}
