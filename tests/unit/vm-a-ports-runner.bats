#!/usr/bin/env bats
# scripts/vm/run-level-a.sh, result port (T140-T146): the guest's protocol lines
# travel on a second serial port (ttyS1, results-boot<N>.log) so that kernel
# printk on the console (ttyS0, serial-boot<N>.log) cannot split them. Driven
# against the stub QEMU in tests/stubs/vm3/: the first "-serial file:" it gets
# is the console (QSTUB_CONSOLE_<N>), the second the result port
# (QSTUB_SERIAL_<N>).
#
# Interface resolutions the runner must follow (see the test report):
#  - every boot: "-serial file:<workdir>/serial-boot<N>.log" first, then
#    "-serial file:<workdir>/results-boot<N>.log"; the kernel command line has
#    console=ttyS0 and never mentions ttyS1;
#  - the kernel command line always contains usb-storage.delay_use=0, before
#    the words of VM_A_EXTRA_APPEND;
#  - only the results file is parsed; markers (PASS, FAIL, SUSPEND, DONE,
#    HIBERNATE) on the console count for nothing, also for the s2idle wake logic;
#  - on a timeout or an early exit stderr gets the console tail and, under a
#    heading of its own that names the results and the boot, the content of
#    results-boot<N>.log.

bats_require_minimum_version 1.5.0

CHECKS=(kernel-release luks-ext4-nvme lsm-no-btf containers nested-kvm
  removable-fs usb-storage usb-net s2idle-resume hibernate-resume)
FIX="$BATS_TEST_DIRNAME/../fixtures/vm-a/three"
PORTS="$BATS_TEST_DIRNAME/../fixtures/vm-a/ports"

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
  mkdir -p "$QSTUB_DIR"
  export QSTUB_DIR
  export VM_A_QEMU="$REPO_ROOT/tests/stubs/vm3/qemu-system-x86_64"
  export VM_A_KVM_DEVICE="$TEST_ROOT/kvm"
  export VM_A_KERNEL_OUT="$KOUT"
  export VM_A_INITRAMFS="$TEST_ROOT/initramfs.img"
  unset VM_A_TIMEOUT VM_A_CHECK_TIMEOUT VM_A_WORKDIR VM_A_EXTRA_APPEND
  unset QSTUB_CONSOLE_1 QSTUB_CONSOLE_2 QSTUB_CONSOLE_3
  export VM_A_WAKE_DELAY=1
  export QSTUB_SERIAL_1="$FIX/boot1-healthy.log" QSTUB_SERIAL_2="$FIX/boot2-healthy.log"
  export QSTUB_SERIAL_3="$FIX/boot3-healthy.log"
}

teardown() {
  common_teardown
}

run_runner() {
  run --separate-stderr "$RUNNER" "$@"
}

argv_of() { cat "$QSTUB_DIR/argv-boot$1"; }

# serial_args N: the values of every -serial option of boot N, one per line.
serial_args() { argv_of "$1" | command grep -x -A1 -- '-serial' | command grep -vx -e '-serial' -e '--'; }

# append_of N: the -append value of boot N.
append_of() { argv_of "$1" | command grep -x -A1 -- '-append' | sed -n 2p; }

monitor_cmds() { tr '\n' ' ' <"$QSTUB_DIR/monitor-boot$1.log" | sed 's/ $//'; }

expect_all_pass() {
  local expected='' c
  for c in "${CHECKS[@]}"; do expected+="PASS $c"$'\n'; done
  [[ "$output"$'\n' == "$expected" ]]
}

# stderr_line_of PATTERN: number of the first stderr line matching the extended
# regex PATTERN (empty when none).
stderr_line_of() { printf '%s\n' "$stderr" | command grep -nE -m1 -- "$1" | cut -d: -f1; }

# assert_results_under_heading BOOT RESULT_LINE_PATTERN: stderr has a heading
# line that names the results and the boot (other than the timeout or early exit
# message itself) before the first line matching RESULT_LINE_PATTERN.
assert_results_under_heading() {
  local boot=$1 first heading='' n=0 line
  first=$(stderr_line_of "$2")
  [[ -n "$first" ]] || { echo "no stderr line matching $2"; return 1; }
  while IFS= read -r line; do
    n=$((n + 1))
    ((n < first)) || break
    [[ "$line" == *"timeout after"* || "$line" == *"QEMU exited"* ]] && continue
    [[ "${line,,}" == *result* && "$line" == *"boot $boot"* ]] && heading=$n
  done <<<"$stderr"
  [[ -n "$heading" ]] || { echo "no heading naming the results of boot $boot before line $first"; return 1; }
}

# T140
@test "every boot gets the console on the first serial file and the results on the second, and the console is ttyS0 only" {
  mkdir "$TEST_ROOT/wd"
  export VM_A_WORKDIR="$TEST_ROOT/wd"
  run_runner
  echo "stderr: $stderr"
  [[ "$status" -eq 0 ]]
  local n
  for n in 1 2 3; do
    [[ "$(serial_args "$n")" == "file:$TEST_ROOT/wd/serial-boot$n.log"$'\n'"file:$TEST_ROOT/wd/results-boot$n.log" ]] ||
      { echo "boot $n: -serial arguments are [$(serial_args "$n")]"; false; }
    [[ " $(append_of "$n") " == *" console=ttyS0 "* ]]
    [[ "$(append_of "$n")" != *ttyS1* ]]
  done
}

# T141
@test "every boot gets usb-storage.delay_use=0 on the kernel command line, with and without VM_A_EXTRA_APPEND" {
  run_runner
  [[ "$status" -eq 0 ]]
  local n
  for n in 1 2 3; do
    [[ " $(append_of "$n") " == *" usb-storage.delay_use=0 "* ]] || { echo "boot $n: [$(append_of "$n")]"; false; }
  done
  export VM_A_EXTRA_APPEND='foo=bar'
  run_runner
  [[ "$status" -eq 0 ]]
  for n in 1 2 3; do
    [[ " $(append_of "$n") " == *" usb-storage.delay_use=0 "* ]] || { echo "boot $n: [$(append_of "$n")]"; false; }
    [[ " $(append_of "$n") " == *" foo=bar "* ]]
  done
}

# T142
@test "the words of VM_A_EXTRA_APPEND come after usb-storage.delay_use=0 so that they can override it" {
  export VM_A_EXTRA_APPEND='usb-storage.delay_use=3 foo=bar'
  run_runner
  [[ "$status" -eq 0 ]]
  local n append before
  for n in 1 2 3; do
    append=" $(append_of "$n") "
    [[ "$append" == *" usb-storage.delay_use=3 foo=bar "* ]] || { echo "boot $n: [$append]"; false; }
    before=${append%% usb-storage.delay_use=3*}
    [[ "$before " == *" usb-storage.delay_use=0 "* ]] || { echo "boot $n: [$append]"; false; }
  done
}

# T143
@test "a result line split by kernel messages on the console does not matter when the result port is clean" {
  mkdir "$TEST_ROOT/wd"
  export VM_A_WORKDIR="$TEST_ROOT/wd"
  export QSTUB_CONSOLE_1="$PORTS/console-split-usb-storage.log"
  run_runner
  echo "stderr: $stderr"
  [[ "$status" -eq 0 ]]
  expect_all_pass
  # the split line reached the console file, the clean one the results file
  command grep -q 'VMTEST PASS usb-\[' "$TEST_ROOT/wd/serial-boot1.log"
  command grep -qx 'VMTEST PASS usb-storage' "$TEST_ROOT/wd/results-boot1.log"
  ! command grep -q 'usb-\[' "$TEST_ROOT/wd/results-boot1.log"
}

# T144
@test "protocol lines that appear only on the console are not results: boot 1 fails as an early exit and its checks have no result" {
  export QSTUB_CONSOLE_1="$FIX/boot1-healthy.log"
  unset QSTUB_SERIAL_1
  run_runner
  echo "stderr: $stderr"
  [[ "$status" -eq 1 ]]
  [[ "$stderr" == *"QEMU exited with status 0"* ]]
  [[ "$stderr" == *"(boot 1)"* ]]
  ! command grep -q '^qemu-start 2' "$STUB_LOG"
  local i
  for i in 0 1 2 3 4 5 6 7; do
    [[ "${lines[i]}" == "FAIL ${CHECKS[i]}: no result" ]] || { echo "line $i: [${lines[i]}]"; false; }
  done
  [[ "${lines[9]}" == "FAIL hibernate-resume: no result" ]]
  [[ "$output" != *"PASS lsm-no-btf"* ]]
}

# T145
@test "SUSPEND on the console alone sends no monitor command" {
  export QSTUB_CONSOLE_3="$FIX/boot3-suspend.log" QSTUB_MODE_3=hang VM_A_TIMEOUT=4 VM_A_WAKE_DELAY=1
  unset QSTUB_SERIAL_3
  run_runner
  echo "stderr: $stderr"
  [[ "$status" -eq 1 ]]
  [[ "$stderr" == *"timeout after 4s"*"(boot 3)"* ]]
  [[ -z "$(monitor_cmds 3)" ]]
}

# T146
@test "a kept workdir after a failure contains results-boot1.log with the results" {
  export QSTUB_SERIAL_1="$BATS_TEST_DIRNAME/../fixtures/vm-a/serial/boot1-fail-containers.log"
  run_runner
  [[ "$status" -eq 1 ]]
  local dirs=("$TMPDIR"/*)
  [[ ${#dirs[@]} -eq 1 && -d "${dirs[0]}" ]]
  [[ -f "${dirs[0]}/serial-boot1.log" ]]
  [[ -f "${dirs[0]}/results-boot1.log" ]]
  command grep -qx 'VMTEST FAIL containers: veth setup failed' "${dirs[0]}/results-boot1.log"
}

@test "a timeout prints the console tail and the results of the boot under a heading of their own" {
  seq -f 'console-line-%03g' 1 60 >"$TEST_ROOT/console.log"
  export QSTUB_CONSOLE_1="$TEST_ROOT/console.log" QSTUB_SERIAL_1="$BATS_TEST_DIRNAME/../fixtures/vm-a/serial/boot1-partial.log"
  export QSTUB_MODE_1=hang VM_A_TIMEOUT=2
  run_runner
  echo "stderr: $stderr"
  [[ "$status" -eq 1 ]]
  [[ "$stderr" == *"vm-a: timeout after 2s waiting for VM results (boot 1)"* ]]
  [[ "$stderr" == *console-line-060* ]]
  [[ "$stderr" == *console-line-011* ]]
  [[ "$stderr" != *console-line-010* ]]
  [[ "$stderr" == *"VMTEST PASS lsm-no-btf"* ]]
  assert_results_under_heading 1 '^VMTEST PASS lsm-no-btf'
}

@test "an early exit prints the console tail and the results of the boot under a heading of their own" {
  export QSTUB_CONSOLE_1="$BATS_TEST_DIRNAME/../fixtures/vm-a/serial/boot1-panic.log"
  export QSTUB_SERIAL_1="$BATS_TEST_DIRNAME/../fixtures/vm-a/serial/boot1-partial.log"
  export QSTUB_MODE_1=exit:3 VM_A_TIMEOUT=60
  run_runner
  echo "stderr: $stderr"
  [[ "$status" -eq 1 ]]
  [[ "$stderr" == *"QEMU exited with status 3"* ]]
  [[ "$stderr" == *"Kernel panic"* ]]
  [[ "$stderr" == *"VMTEST PASS lsm-no-btf"* ]]
  assert_results_under_heading 1 '^VMTEST PASS lsm-no-btf'
}
