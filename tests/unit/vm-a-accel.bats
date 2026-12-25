#!/usr/bin/env bats
# scripts/vm/run-level-a.sh, VM_A_ACCEL=kvm|tcg (default kvm): level A under
# emulation, for machines without KVM.  Driven against the stub QEMU in
# tests/stubs/vm/; nothing is booted.

# run_runner takes no arguments here; each test exports what it needs.
# shellcheck disable=SC2030,SC2031,SC2119,SC2120

bats_require_minimum_version 1.5.0

FIX="$BATS_TEST_DIRNAME/../fixtures/vm-a/serial"

setup() {
  load ../helpers/common
  common_setup
  use_stubs
  COPY="$TEST_ROOT/repo"
  copy_repo_tree "$COPY" scripts
  mkdir -p "$COPY/channel/thinkpad-p14s-gen1-amd/packages"
  printf '(define %%linux-version "7.3.6")\n' >"$COPY/channel/thinkpad-p14s-gen1-amd/packages/linux.scm"
  RUNNER="$COPY/scripts/vm/run-level-a.sh"
  KOUT="$TEST_ROOT/kernel-out"
  mkdir -p "$KOUT/lib/modules/7.3.6-p14s-gen1-amd"
  : >"$KOUT/bzImage"
  : >"$KOUT/lib/modules/7.3.6-p14s-gen1-amd/modules.dep"
  : >"$TEST_ROOT/initramfs.img"
  : >"$TEST_ROOT/kvm"
  QSTUB_DIR="$TEST_ROOT/q"
  mkdir -p "$QSTUB_DIR" "$TEST_ROOT/wd"
  export QSTUB_DIR
  export VM_A_QEMU="$REPO_ROOT/tests/stubs/vm/qemu-system-x86_64"
  export VM_A_KVM_DEVICE="$TEST_ROOT/kvm"
  export VM_A_KERNEL_OUT="$KOUT"
  export VM_A_INITRAMFS="$TEST_ROOT/initramfs.img"
  export VM_A_WORKDIR="$TEST_ROOT/wd"
  unset VM_A_ACCEL VM_A_TIMEOUT VM_A_CHECK_TIMEOUT VM_A_EXTRA_APPEND
  export QSTUB_SERIAL_1="$FIX/boot1-healthy.log" QSTUB_SERIAL_2="$FIX/boot2-healthy.log"
}

teardown() {
  common_teardown
}

run_runner() {
  run --separate-stderr timeout 120 "$RUNNER" "$@"
  echo "status=$status"
  echo "stdout: $output"
  echo "stderr: $stderr"
}

argv_of() { cat "$QSTUB_DIR/argv-boot$1"; }
# values_of N FLAG: every argument that follows FLAG in boot N's argv.
values_of() { awk -v f="$2" 'want { print; want = 0 } $0 == f { want = 1 }' "$QSTUB_DIR/argv-boot$1"; }

# without_accel N: boot N's argv without the accelerator and CPU selection.
without_accel() {
  awk 'skip { skip = 0; next }
       $0 == "-enable-kvm" { next }
       $0 == "-accel" || $0 == "-cpu" { skip = 1; next }
       { print }' "$QSTUB_DIR/argv-boot$1"
}

# assert_emulated N: boot N asks for TCG with every CPU feature and never for KVM.
assert_emulated() {
  argv_of "$1"
  [[ "$(values_of "$1" -accel)" == tcg ]]
  [[ "$(values_of "$1" -cpu)" == max ]]
  run command grep -iE -x -e '-enable-kvm|host|.*accel=.*kvm.*' "$QSTUB_DIR/argv-boot$1"
  [[ "$status" -eq 1 ]]
}

# assert_kvm N: boot N asks for KVM with the host CPU, as before.
assert_kvm() {
  argv_of "$1"
  [[ "$(argv_of "$1" | command grep -c -x -e '-enable-kvm')" -eq 1 ]]
  [[ "$(values_of "$1" -cpu)" == host ]]
  [[ "$(values_of "$1" -machine)" == q35 ]]
  [[ -z "$(values_of "$1" -accel)" ]]
}

@test "CI-T396 with VM_A_ACCEL=tcg every boot is emulated with all CPU features and no KVM option" {
  export VM_A_ACCEL=tcg
  run_runner
  [[ "$status" -eq 0 ]]
  [[ "${#lines[@]}" -eq 10 ]]
  local n
  for n in 1 2 3; do
    assert_emulated "$n"
  done
}

@test "CI-T396 emulation needs no KVM device" {
  export VM_A_ACCEL=tcg VM_A_KVM_DEVICE="$TEST_ROOT/no-such-kvm"
  run_runner
  [[ "$status" -eq 0 ]]
  [[ "${#lines[@]}" -eq 10 ]]
  assert_emulated 1
}

@test "CI-T396 emulation changes only the accelerator and the CPU of the machine" {
  run_runner
  [[ "$status" -eq 0 ]]
  local kvm_args
  kvm_args=$(without_accel 1)
  export VM_A_ACCEL=tcg
  run_runner
  [[ "$status" -eq 0 ]]
  assert_emulated 1
  diff <(echo "$kvm_args") <(without_accel 1)
}

@test "CI-T397 by default QEMU gets the KVM arguments as before, the same as with VM_A_ACCEL=kvm" {
  run_runner
  [[ "$status" -eq 0 ]]
  local n default
  for n in 1 2 3; do
    assert_kvm "$n"
  done
  default=$(argv_of 1)
  export VM_A_ACCEL=kvm
  run_runner
  [[ "$status" -eq 0 ]]
  diff <(echo "$default") <(argv_of 1)
}

@test "CI-T397 without VM_A_ACCEL, or with kvm, a missing KVM device is still exit 2" {
  export VM_A_KVM_DEVICE="$TEST_ROOT/no-such-kvm"
  run_runner
  [[ "$status" -eq 2 ]]
  [[ "$stderr" == *"$VM_A_KVM_DEVICE"* ]]
  export VM_A_ACCEL=kvm
  run_runner
  [[ "$status" -eq 2 ]]
  run command grep -q '^qemu-start' "$STUB_LOG"
  [[ "$status" -eq 1 ]]
}

@test "CI-T398 any other VM_A_ACCEL is exit 2 and QEMU is not started" {
  local value
  for value in hvf TCG KVM kvm,tcg ' tcg' 'tcg -cpu host' none; do
    export VM_A_ACCEL="$value"
    echo "VM_A_ACCEL='$value'"
    run_runner
    [[ "$status" -eq 2 ]]
    [[ -z "$output" ]]
    [[ -n "$stderr" ]]
  done
  run command grep -q '^qemu-start' "$STUB_LOG"
  [[ "$status" -eq 1 ]]
}
