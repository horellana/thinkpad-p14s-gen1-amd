#!/usr/bin/env bats
# T133: the level A runner against the real linux.scm (a copy of the real
# repo), with the stub QEMU and a fake kernel-out. Guards against drift
# between the runner's release string and the version the channel defines.

bats_require_minimum_version 1.5.0

SCM=channel/thinkpad-p14s-gen1-amd/packages/linux.scm

setup() {
  load ../helpers/common
  common_setup
  use_stubs
  COPY="$TEST_ROOT/repo"
  copy_repo_tree "$COPY"
  [[ -f "$COPY/$SCM" ]]
  [[ -x "$COPY/scripts/vm/run-level-a.sh" ]]
  # shellcheck source=scripts/lib/kernel-release.sh
  . "$REPO_ROOT/scripts/lib/kernel-release.sh"
  EXPECTED=$(kernel_release "$REPO_ROOT/$SCM")
  [[ "$EXPECTED" == *-p14s-gen1-amd ]]
  KOUT="$TEST_ROOT/kernel-out"
  mkdir -p "$KOUT/lib/modules/$EXPECTED"
  : >"$KOUT/bzImage"
  : >"$KOUT/lib/modules/$EXPECTED/modules.dep"
  : >"$TEST_ROOT/initramfs.img"
  : >"$TEST_ROOT/kvm"
  QSTUB_DIR="$TEST_ROOT/q"
  mkdir -p "$QSTUB_DIR"
  export QSTUB_DIR
  export VM_A_QEMU="$REPO_ROOT/tests/stubs/vm/qemu-system-x86_64"
  export VM_A_KVM_DEVICE="$TEST_ROOT/kvm"
  export VM_A_KERNEL_OUT="$KOUT"
  export VM_A_INITRAMFS="$TEST_ROOT/initramfs.img"
  unset VM_A_TIMEOUT VM_A_CHECK_TIMEOUT VM_A_WORKDIR VM_A_EXTRA_APPEND
  FIX="$REPO_ROOT/tests/fixtures/vm-a/serial"
  export QSTUB_SERIAL_1="$FIX/boot1-healthy.log" QSTUB_SERIAL_2="$FIX/boot2-healthy.log"
}

teardown() {
  common_teardown
}

@test "the runner passes the release derived from the real linux.scm to the guest on the kernel command line" {
  run --separate-stderr "$COPY/scripts/vm/run-level-a.sh"
  echo "stderr: $stderr"
  [[ "$status" -eq 0 ]]
  append=$(command grep -x -A1 -- '-append' "$QSTUB_DIR/argv-boot1" | sed -n 2p)
  echo "append: $append"
  [[ " $append " == *" vmtest.release=$EXPECTED "* ]]
}
