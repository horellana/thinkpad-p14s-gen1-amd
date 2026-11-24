#!/usr/bin/env bats
# Level A VM tests (T108-T110): boot the real kernel under QEMU/KVM with the
# generated minimal initramfs. Run with
#   VM_KERNEL_OUT=<kernel output> guix shell -m manifest.scm -- \
#     bats -r tests/vm --filter-tags vm,level-a
# Skipped (or failed with VM_TESTS_REQUIRED=1) when the kernel or KVM is missing.

bats_require_minimum_version 1.5.0

CHECKS=(kernel-release luks-ext4-nvme lsm-no-btf containers nested-kvm
  removable-fs usb-storage usb-net s2idle-resume hibernate-resume)

setup() {
  load ../helpers/common
  common_setup
  require_vm
  RUNNER="$REPO_ROOT/scripts/vm/run-level-a.sh"
}

teardown() {
  common_teardown
}

# bats test_tags=vm,level-a
@test "the real kernel passes all ten level A checks" {
  run --separate-stderr "$RUNNER" --kernel-out "$VM_KERNEL_OUT"
  echo "$output"
  echo "$stderr" >&2
  [[ "$status" -eq 0 ]]
  local expected='' c
  for c in "${CHECKS[@]}"; do expected+="PASS $c"$'\n'; done
  [[ "$output"$'\n' == "$expected" ]]
}

# bats test_tags=vm,level-a
@test "an initramfs without dm_crypt fails luks-ext4-nvme and the checks that do not need LUKS still pass" {
  local img="$TEST_ROOT/no-dm-crypt.img"
  run "$REPO_ROOT/scripts/vm/make-initramfs.sh" --kernel-out "$VM_KERNEL_OUT" --out "$img" --exclude-module dm_crypt
  [[ "$status" -eq 0 ]]
  run --separate-stderr "$RUNNER" --kernel-out "$VM_KERNEL_OUT" --initramfs "$img"
  echo "$output"
  echo "$stderr" >&2
  [[ "$status" -eq 1 ]]
  [[ "$output" =~ (^|$'\n')FAIL\ luks-ext4-nvme:\ [^$'\n']*dm[-_]crypt ]]
  local c
  for c in kernel-release lsm-no-btf containers nested-kvm removable-fs usb-storage usb-net s2idle-resume; do
    [[ "$output" == *"PASS $c"* ]] || { echo "expected PASS $c"; false; }
  done
}

# bats test_tags=vm,level-a
@test "a kernel that cannot start its init fails fast with a kernel panic in the serial tail" {
  export VM_A_EXTRA_APPEND='rdinit=/nonexistent'
  local start=$SECONDS
  run --separate-stderr "$RUNNER" --kernel-out "$VM_KERNEL_OUT" --timeout 300
  echo "$stderr" >&2
  [[ "$status" -eq 1 ]]
  [[ $((SECONDS - start)) -lt 120 ]]
  [[ "$stderr" == *"Kernel panic"* ]]
}
