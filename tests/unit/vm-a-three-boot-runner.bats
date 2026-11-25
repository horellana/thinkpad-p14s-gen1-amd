#!/usr/bin/env bats
# scripts/vm/run-level-a.sh, three-boot flow (T103, T91b, T99b, T90b): s2idle
# runs in its own third boot, with the QEMU human monitor available to wake a
# guest that does not wake from the RTC alarm. Driven against the stub QEMU in
# tests/stubs/vm3/, which replays scripted serial output per boot, serves the
# monitor fifos <workdir>/monitor.in and monitor.out and records the monitor
# commands it receives in $QSTUB_DIR/monitor-boot<N>.log.
#
# Interface resolutions the runner must follow (see the test report):
#  - QEMU gets "-monitor pipe:<workdir>/monitor" in every boot;
#  - boot 3 starts after boot 2 ended, whatever boot 2 reported;
#  - after "VMTEST SUSPEND" with no result for VM_A_WAKE_DELAY seconds the
#    runner writes the line "system_wakeup" to the monitor, and after another
#    VM_A_WAKE_DELAY seconds without result the line "system_powerdown";
#    nothing is sent once a result is on the serial log;
#  - the wake source that preceded the result is named on stderr: the monitor
#    command name ("system_wakeup" or "system_powerdown") when one was needed;
#  - a boot 3 that times out or exits early fails only s2idle-resume, which
#    then reads "FAIL s2idle-resume: no result"; the other lines keep theirs;
#  - protocol lines come from the result port (QSTUB_SERIAL_<N>, the second
#    -serial); kernel messages (QSTUB_CONSOLE_<N>, the first -serial) only feed
#    the diagnostics.

bats_require_minimum_version 1.5.0

CHECKS=(kernel-release luks-ext4-nvme lsm-no-btf containers nested-kvm
  removable-fs usb-storage usb-net s2idle-resume hibernate-resume)
FIX="$BATS_TEST_DIRNAME/../fixtures/vm-a/three"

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
arg_after() { argv_of "$1" | command grep -x -A1 -- "$2" | sed -n 2p; }

# monitor_cmds N: the monitor commands boot N received, space separated.
monitor_cmds() { tr '\n' ' ' <"$QSTUB_DIR/monitor-boot$1.log" | sed 's/ $//'; }

expect_all_pass() {
  local expected='' c
  for c in "${CHECKS[@]}"; do expected+="PASS $c"$'\n'; done
  [[ "$output"$'\n' == "$expected" ]]
}

qemu_dead() {
  local pid state n
  pid=$(cat "$QSTUB_DIR/qemu-$1.pid")
  for n in 1 2 3 4 5 6 7 8 9 10; do
    state=$(sed -n 's/^State:[[:space:]]*\(.\).*/\1/p' "/proc/$pid/status" 2>/dev/null || true)
    [[ -z "$state" || "$state" == Z ]] && return 0
    sleep 0.2
  done
  return 1
}

# T91b
@test "a healthy three-boot run prints ten PASS lines in order, exits 0 and runs the boots one after the other" {
  run_runner
  echo "stderr: $stderr"
  [[ "$status" -eq 0 ]]
  expect_all_pass
  local ev
  ev=$(command grep -E '^qemu-(start|end)' "$STUB_LOG" | awk '{printf "%s%s", sep, $1 " " $2; sep=" "}')
  [[ "$ev" == "qemu-start 1 qemu-end 1 qemu-start 2 qemu-end 2 qemu-start 3 qemu-end 3" ]]
}

@test "boot 3 starts after boot 2 reports that nothing was resumed and still reports s2idle-resume" {
  export QSTUB_SERIAL_2="$FIX/boot2-fail.log"
  run_runner
  echo "stderr: $stderr"
  [[ "$status" -eq 1 ]]
  [[ ${#lines[@]} -eq 10 ]]
  [[ "${lines[8]}" == "PASS s2idle-resume" ]]
  [[ "${lines[9]}" == "FAIL hibernate-resume: no hibernation image was resumed" ]]
  command grep -q '^qemu-start 3 ' "$STUB_LOG"
}

@test "a FAIL result reported by boot 3 is printed at the s2idle-resume place with its detail" {
  export QSTUB_SERIAL_3="$FIX/boot3-fail.log"
  run_runner
  [[ "$status" -eq 1 ]]
  [[ ${#lines[@]} -eq 10 ]]
  [[ "${lines[7]}" == "PASS usb-net" ]]
  [[ "${lines[8]}" == "FAIL s2idle-resume: write to /sys/power/state failed" ]]
  [[ "${lines[9]}" == "PASS hibernate-resume" ]]
}

@test "boot 3 gets the vmtest.boot=3 command line, the same devices as boot 1 and no virtio" {
  run_runner
  [[ "$status" -eq 0 ]]
  [[ " $(arg_after 3 -append) " == *" vmtest.boot=3 "* ]]
  [[ " $(arg_after 3 -append) " == *" vmtest.release=7.3.6-p14s-gen1-amd "* ]]
  [[ "$(arg_after 3 -serial)" == *serial-boot3.log ]]
  norm() { argv_of "$1" | sed 's/vmtest\.boot=[0-9]/vmtest.boot=N/; s/serial-boot[0-9]/serial-bootN/; s/results-boot[0-9]/results-bootN/'; }
  [[ "$(norm 1)" == "$(norm 3)" ]]
  ! argv_of 3 | command grep -qi virtio
}

# T90b
@test "every boot gets a monitor pipe in the workdir on its command line" {
  mkdir "$TEST_ROOT/wd"
  export VM_A_WORKDIR="$TEST_ROOT/wd"
  run_runner
  echo "stderr: $stderr"
  [[ "$status" -eq 0 ]]
  local n
  for n in 1 2 3; do
    [[ "$(arg_after "$n" -monitor)" == "pipe:$TEST_ROOT/wd/monitor" ]] ||
      { echo "boot $n: -monitor is [$(arg_after "$n" -monitor)]"; false; }
  done
}

# T103
@test "a guest that suspended and does not wake by itself gets system_wakeup after the wake delay" {
  export QSTUB_SERIAL_3="$FIX/boot3-suspend.log" QSTUB_AFTER_CMD_3=system_wakeup \
    QSTUB_AFTER_SERIAL_3="$FIX/boot3-result-pass.log" VM_A_TIMEOUT=30
  run_runner
  echo "stderr: $stderr"
  [[ "$status" -eq 0 ]]
  expect_all_pass
  [[ "$(monitor_cmds 3)" == system_wakeup ]]
  [[ "$stderr" == *system_wakeup* ]]
}

@test "when system_wakeup does not help either the guest gets system_powerdown after another wake delay" {
  export QSTUB_SERIAL_3="$FIX/boot3-suspend.log" QSTUB_AFTER_CMD_3=system_powerdown \
    QSTUB_AFTER_SERIAL_3="$FIX/boot3-result-pass.log" VM_A_TIMEOUT=30
  run_runner
  echo "stderr: $stderr"
  [[ "$status" -eq 0 ]]
  expect_all_pass
  [[ "$(monitor_cmds 3)" == "system_wakeup system_powerdown" ]]
  [[ "$stderr" == *system_powerdown* ]]
}

@test "no monitor command is sent when the result arrives before the wake delay" {
  export QSTUB_SERIAL_3="$FIX/boot3-suspend.log" QSTUB_AFTER_DELAY_3=0.3 \
    QSTUB_AFTER_SERIAL_3="$FIX/boot3-result-pass.log" VM_A_WAKE_DELAY=2 VM_A_TIMEOUT=30
  run_runner
  echo "stderr: $stderr"
  [[ "$status" -eq 0 ]]
  expect_all_pass
  [[ -z "$(monitor_cmds 3)" ]]
}

@test "no monitor command is sent in boots that never suspend" {
  run_runner
  [[ "$status" -eq 0 ]]
  [[ -z "$(monitor_cmds 1)" && -z "$(monitor_cmds 2)" && -z "$(monitor_cmds 3)" ]]
}

# T99b
@test "a boot 3 that hangs after suspending times out naming boot 3 and fails only s2idle-resume" {
  export QSTUB_SERIAL_3="$FIX/boot3-suspend.log" QSTUB_MODE_3=hang VM_A_TIMEOUT=6
  local start=$SECONDS
  run_runner
  echo "stderr: $stderr"
  [[ "$status" -eq 1 ]]
  [[ $((SECONDS - start)) -le 20 ]]
  [[ "$stderr" == *"vm-a: timeout after 6s waiting for VM results (boot 3)"* ]]
  [[ "$stderr" == *"VMTEST SUSPEND"* ]]
  [[ ${#lines[@]} -eq 10 ]]
  local i
  for i in 0 1 2 3 4 5 6 7; do
    [[ "${lines[i]}" == "PASS ${CHECKS[i]}" ]] || { echo "line $i: [${lines[i]}]"; false; }
  done
  [[ "${lines[8]}" == "FAIL s2idle-resume: no result" ]]
  [[ "${lines[9]}" == "PASS hibernate-resume" ]]
  qemu_dead 3
}

@test "a boot 3 that exits before any result fails only s2idle-resume with the exit status and the serial tail" {
  unset QSTUB_SERIAL_3
  export QSTUB_CONSOLE_3="$FIX/boot3-crash.log" QSTUB_MODE_3=exit:3 VM_A_TIMEOUT=60
  local start=$SECONDS
  run_runner
  echo "stderr: $stderr"
  [[ "$status" -eq 1 ]]
  [[ $((SECONDS - start)) -le 15 ]]
  [[ "$stderr" == *"QEMU exited with status 3"* ]]
  [[ "$stderr" == *"Kernel panic"* ]]
  [[ ${#lines[@]} -eq 10 ]]
  [[ "${lines[7]}" == "PASS usb-net" ]]
  [[ "${lines[8]}" == "FAIL s2idle-resume: no result" ]]
  [[ "${lines[9]}" == "PASS hibernate-resume" ]]
}
