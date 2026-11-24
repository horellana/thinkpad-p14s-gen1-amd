#!/usr/bin/env bats
# Level B: Guix System boots with linux-thinkpad-p14s-gen1-amd in a VM, Shepherd
# reaches its services and Docker runs a container from a locally loaded image
# (uname -r ends in -p14s-gen1-amd). Real boot: skipped without KVM and a built
# kernel; builds the kernel on first run.

setup() {
  load ../helpers/common
  require_vm
}

# bats test_tags=vm,level-b
@test "Guix System boots the custom kernel and Docker runs a container from a local image" {
  run guix build -L "$REPO_ROOT/channel" -f "$REPO_ROOT/scripts/vm/level-b.scm"
  echo "$output" >&3
  [ "$status" -eq 0 ]
}
