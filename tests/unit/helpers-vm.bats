#!/usr/bin/env bats
# require_vm in tests/helpers/common.bash. bats' skip cannot be observed from
# inside a test, so each case runs the helper in a child bash with skip replaced.

setup() {
  load ../helpers/common
  common_setup
  mkdir -p "$TEST_ROOT/out"
  : >"$TEST_ROOT/out/bzImage"
  : >"$TEST_ROOT/kvm"
}

teardown() {
  common_teardown
}

# call_require_vm: run require_vm in a clean child with the current exports.
call_require_vm() {
  run bash -c 'skip() { echo "SKIP: $*"; exit 77; }; source "$1"; require_vm || exit 1; echo RAN' _ "$REPO_ROOT/tests/helpers/common.bash"
}

@test "require_vm passes when the kernel output has a bzImage and the KVM device is rw" {
  export VM_KERNEL_OUT="$TEST_ROOT/out" VM_A_KVM_DEVICE="$TEST_ROOT/kvm"
  unset VM_TESTS_REQUIRED
  call_require_vm
  [[ "$status" -eq 0 ]]
  [[ "$output" == RAN ]]
}

@test "require_vm skips with a message when VM_KERNEL_OUT is unset" {
  unset VM_KERNEL_OUT VM_TESTS_REQUIRED
  export VM_A_KVM_DEVICE="$TEST_ROOT/kvm"
  call_require_vm
  [[ "$status" -eq 77 ]]
  [[ "$output" == *"VM_KERNEL_OUT"* ]]
  [[ "$output" != *RAN* ]]
}

@test "require_vm skips when VM_KERNEL_OUT has no bzImage" {
  rm "$TEST_ROOT/out/bzImage"
  export VM_KERNEL_OUT="$TEST_ROOT/out" VM_A_KVM_DEVICE="$TEST_ROOT/kvm"
  unset VM_TESTS_REQUIRED
  call_require_vm
  [[ "$status" -eq 77 ]]
  [[ "$output" == *"bzImage"* ]]
}

@test "require_vm skips when the KVM device override does not exist" {
  export VM_KERNEL_OUT="$TEST_ROOT/out" VM_A_KVM_DEVICE="$TEST_ROOT/no-such-kvm"
  unset VM_TESTS_REQUIRED
  call_require_vm
  [[ "$status" -eq 77 ]]
  [[ "$output" == *"no-such-kvm"* ]]
}

@test "require_vm skips when the KVM device is not writable" {
  [[ "$(id -u)" -ne 0 ]] || skip "root can write any file"
  chmod 444 "$TEST_ROOT/kvm"
  export VM_KERNEL_OUT="$TEST_ROOT/out" VM_A_KVM_DEVICE="$TEST_ROOT/kvm"
  unset VM_TESTS_REQUIRED
  call_require_vm
  [[ "$status" -eq 77 ]]
}

@test "require_vm fails instead of skipping when VM_TESTS_REQUIRED=1 and a prerequisite is missing" {
  unset VM_KERNEL_OUT
  export VM_TESTS_REQUIRED=1 VM_A_KVM_DEVICE="$TEST_ROOT/kvm"
  call_require_vm
  [[ "$status" -ne 0 ]]
  [[ "$status" -ne 77 ]]
  [[ "$output" != *RAN* ]]
  [[ "$output" != SKIP* ]]
  [[ "$output" == *"VM_KERNEL_OUT"* ]]
}

@test "require_vm with VM_TESTS_REQUIRED=1 still passes when prerequisites are present" {
  export VM_KERNEL_OUT="$TEST_ROOT/out" VM_A_KVM_DEVICE="$TEST_ROOT/kvm" VM_TESTS_REQUIRED=1
  call_require_vm
  [[ "$status" -eq 0 ]]
  [[ "$output" == RAN ]]
}
