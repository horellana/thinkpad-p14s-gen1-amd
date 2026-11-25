#!/usr/bin/env bats
# scripts/vm/run-level-a.sh: the guest memory passed to QEMU with -m (MiB).
# Default 2048 (1024 was too little for the guest); VM_A_MEMORY overrides it.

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
  KOUT="$TEST_ROOT/kernel-out"
  mkdir -p "$KOUT/lib/modules/7.3.6-p14s-gen1-amd"
  : >"$KOUT/bzImage"
  : >"$KOUT/lib/modules/7.3.6-p14s-gen1-amd/modules.dep"
  : >"$TEST_ROOT/initramfs.img"
  : >"$TEST_ROOT/kvm"
  QSTUB_DIR="$TEST_ROOT/q"
  mkdir -p "$QSTUB_DIR"
  export QSTUB_DIR
  export VM_A_QEMU="$REPO_ROOT/tests/stubs/vm/qemu-system-x86_64"
  export VM_A_KVM_DEVICE="$TEST_ROOT/kvm"
  export VM_A_KERNEL_OUT="$KOUT"
  export VM_A_INITRAMFS="$TEST_ROOT/initramfs.img"
  unset VM_A_TIMEOUT VM_A_CHECK_TIMEOUT VM_A_WORKDIR VM_A_EXTRA_APPEND VM_A_MEMORY
  export QSTUB_SERIAL_1="$FIX/boot1-healthy.log" QSTUB_SERIAL_2="$FIX/boot2-healthy.log"
}

teardown() {
  common_teardown
}

# arg_after N FLAG: the argument following FLAG in boot N's argv.
arg_after() { command grep -x -A1 -- "$2" "$QSTUB_DIR/argv-boot$1" | sed -n 2p; }

@test "the guest gets 2048 MiB of memory by default in both boots" {
  run --separate-stderr "$COPY/scripts/vm/run-level-a.sh"
  [[ "$status" -eq 0 ]]
  [[ "$(arg_after 1 -m)" == 2048 ]]
  [[ "$(arg_after 2 -m)" == 2048 ]]
}

@test "VM_A_MEMORY overrides the guest memory in both boots" {
  export VM_A_MEMORY=3072
  run --separate-stderr "$COPY/scripts/vm/run-level-a.sh"
  [[ "$status" -eq 0 ]]
  [[ "$(arg_after 1 -m)" == 3072 ]]
  [[ "$(arg_after 2 -m)" == 3072 ]]
}
