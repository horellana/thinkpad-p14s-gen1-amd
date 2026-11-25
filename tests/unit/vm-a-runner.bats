#!/usr/bin/env bats
# scripts/vm/run-level-a.sh (T90-T102): the level A runner, driven against the
# stub QEMU in tests/stubs/vm/ which replays scripted serial output.
#
# Interface resolutions the runner must follow (see the test report):
#  - result lines go to stdout, diagnostics (timeout, early exit, serial tail,
#    workdir path) to stderr; only serial lines that START with "VMTEST "
#    (after removing a trailing CR) count;
#  - on timeout or early exit the runner still prints one line per check:
#    PASS/FAIL as received, "FAIL <check>: no result" for the missing ones;
#  - a second result for a check replaces its line with
#    "FAIL <check>: duplicate result"; an unknown check name prints
#    "FAIL <name>: unknown check";
#  - early exit message contains "QEMU exited with status <N>";
#  - boot 2 starts only after HIBERNATE was seen in boot 1 and QEMU exited;
#    without HIBERNATE a DONE in boot 1 ends the run; boot 3 (s2idle) follows
#    boot 2 and is covered by vm-a-three-boot-runner.bats, here the stub's
#    default healthy boot 3 supplies PASS s2idle-resume;
#  - the generator is called as make-initramfs.sh --kernel-out <dir> --out <f>
#    and <f> becomes -initrd;
#  - QEMU gets an "-rtc" option;
#  - guest protocol lines arrive on the result port (the second -serial,
#    results-boot<N>.log); the console (the first -serial, serial-boot<N>.log)
#    only feeds the diagnostics. The stub replays QSTUB_SERIAL_<N> into the
#    result port and QSTUB_CONSOLE_<N> into the console (see
#    vm-a-ports-runner.bats for the port routing itself).

bats_require_minimum_version 1.5.0

CHECKS=(kernel-release luks-ext4-nvme lsm-no-btf containers nested-kvm
  removable-fs usb-storage usb-net s2idle-resume hibernate-resume)
FIX="$BATS_TEST_DIRNAME/../fixtures/vm-a/serial"

setup() {
  load ../helpers/common
  common_setup
  use_stubs
  COPY="$TEST_ROOT/repo"
  copy_repo_tree "$COPY" scripts
  mkdir -p "$COPY/channel/thinkpad-p14s-gen1-amd/packages"
  printf '(define %%linux-version "7.3.6")\n' >"$COPY/channel/thinkpad-p14s-gen1-amd/packages/linux.scm"
  mkdir -p "$COPY/scripts/vm"
  RUNNER="$COPY/scripts/vm/run-level-a.sh"
  KOUT="$TEST_ROOT/kernel-out"
  make_kernel_out "$KOUT"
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
  export QSTUB_SERIAL_1="$FIX/boot1-healthy.log" QSTUB_SERIAL_2="$FIX/boot2-healthy.log"
}

teardown() {
  common_teardown
}

make_kernel_out() {
  mkdir -p "$1/lib/modules/7.3.6-p14s-gen1-amd"
  : >"$1/bzImage"
  : >"$1/lib/modules/7.3.6-p14s-gen1-amd/modules.dep"
}

run_runner() {
  run --separate-stderr "$RUNNER" "$@"
}

# argv_of N: the recorded QEMU arguments of boot N, one per line.
argv_of() { cat "$QSTUB_DIR/argv-boot$1"; }

# arg_after N FLAG: the argument following FLAG in boot N's argv.
arg_after() { argv_of "$1" | command grep -x -A1 -- "$2" | sed -n 2p; }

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

# T90
@test "QEMU is started with KVM, host CPU, no default devices, kernel, initramfs, serial file and the kernel command line" {
  mkdir "$TEST_ROOT/wd"
  export VM_A_WORKDIR="$TEST_ROOT/wd"
  run_runner
  echo "stderr: $stderr"
  [[ "$status" -eq 0 ]]
  argv_of 1 | command grep -qx -- '-enable-kvm'
  argv_of 1 | command grep -qx -- '-nodefaults'
  argv_of 1 | command grep -qx -- '-no-reboot'
  [[ "$(arg_after 1 -cpu)" == host ]]
  [[ "$(arg_after 1 -kernel)" == "$KOUT/bzImage" ]]
  [[ "$(arg_after 1 -initrd)" == "$TEST_ROOT/initramfs.img" ]]
  [[ "$(arg_after 1 -serial)" == "file:$TEST_ROOT/wd/serial-boot1.log" ]]
  argv_of 1 | command grep -q -- '^-rtc'
  local append
  append=$(arg_after 1 -append)
  [[ " $append " == *" console=ttyS0 "* ]]
  [[ " $append " == *" panic=-1 "* ]]
  [[ " $append " == *" vmtest.boot=1 "* ]]
  [[ " $append " == *" vmtest.release=7.3.6-p14s-gen1-amd "* ]]
  [[ " $append " == *" vmtest.check_timeout=120 "* ]]
  local dev
  for dev in nvme qemu-xhci usb-uas usb-storage usb-net; do
    argv_of 1 | command grep -q -- "$dev"
  done
  ! argv_of 1 | command grep -qi virtio
  ! argv_of 2 | command grep -qi virtio
}

@test "VM_A_CHECK_TIMEOUT and VM_A_EXTRA_APPEND reach the kernel command line" {
  export VM_A_CHECK_TIMEOUT=45 VM_A_EXTRA_APPEND='foo=bar'
  run_runner
  [[ "$status" -eq 0 ]]
  local append
  append=$(arg_after 1 -append)
  [[ " $append " == *" vmtest.check_timeout=45 "* ]]
  [[ " $append " == *" foo=bar "* ]]
}

@test "VM_A_QEMU selects the QEMU binary and the default is qemu-system-x86_64 from PATH" {
  mkdir "$TEST_ROOT/bin"
  ln -s "$REPO_ROOT/tests/stubs/vm/qemu-system-x86_64" "$TEST_ROOT/bin/custom-qemu"
  export VM_A_QEMU="$TEST_ROOT/bin/custom-qemu"
  run_runner
  [[ "$status" -eq 0 ]]
  command grep -q "^qemu-start 1 $TEST_ROOT/bin/custom-qemu\$" "$STUB_LOG"
  : >"$STUB_LOG"
  unset VM_A_QEMU
  PATH="$REPO_ROOT/tests/stubs/vm:$PATH" run_runner
  [[ "$status" -eq 0 ]]
  command grep -q '^qemu-start 1 .*/tests/stubs/vm/qemu-system-x86_64$' "$STUB_LOG"
}

# T91
@test "a healthy run prints ten PASS lines in order, exits 0 and starts each boot only after the previous one ended" {
  run_runner
  echo "stderr: $stderr"
  [[ "$status" -eq 0 ]]
  expect_all_pass
  local ev
  ev=$(command grep -E '^qemu-(start|end)' "$STUB_LOG" | awk '{printf "%s%s", sep, $1 " " $2; sep=" "}')
  [[ "$ev" == "qemu-start 1 qemu-end 1 qemu-start 2 qemu-end 2 qemu-start 3 qemu-end 3" ]]
  command grep -qx 'qemu-initrd yes' "$STUB_LOG"
}

@test "boot 2 uses the same devices and drives as boot 1 apart from the boot number and the serial file" {
  run_runner
  [[ "$status" -eq 0 ]]
  norm() { argv_of "$1" | sed 's/vmtest\.boot=[0-9]/vmtest.boot=N/; s/serial-boot[0-9]/serial-bootN/; s/results-boot[0-9]/results-bootN/'; }
  [[ "$(norm 1)" == "$(norm 2)" ]]
  [[ " $(arg_after 2 -append) " == *" vmtest.boot=2 "* ]]
  [[ "$(arg_after 2 -serial)" == *serial-boot2.log ]]
}

# T92
@test "a FAIL result is printed with its detail, the other checks keep their lines and the exit status is 1" {
  export QSTUB_SERIAL_1="$FIX/boot1-fail-containers.log"
  run_runner
  [[ "$status" -eq 1 ]]
  [[ "${lines[3]}" == "FAIL containers: veth setup failed" ]]
  [[ "${lines[0]}" == "PASS kernel-release" ]]
  [[ "${lines[9]}" == "PASS hibernate-resume" ]]
  [[ ${#lines[@]} -eq 10 ]]
}

@test "a DONE in boot 1 without HIBERNATE ends the run without a second boot" {
  export QSTUB_SERIAL_1="$FIX/boot1-hibernate-write-fails.log"
  run_runner
  [[ "$status" -eq 1 ]]
  [[ "${lines[9]}" == "FAIL hibernate-resume: write to /sys/power/state failed" ]]
  ! command grep -q '^qemu-start 2' "$STUB_LOG"
}

# T93
@test "a missing result after DONE is reported as FAIL no result at its place" {
  export QSTUB_SERIAL_1="$FIX/boot1-missing-usb-net.log"
  run_runner
  [[ "$status" -eq 1 ]]
  [[ "${lines[7]}" == "FAIL usb-net: no result" ]]
  [[ "${lines[6]}" == "PASS usb-storage" ]]
  [[ "${lines[8]}" == "PASS s2idle-resume" ]]
}

# T94
@test "kernel noise, CRLF line endings and mid-line marker text are tolerated" {
  export QSTUB_SERIAL_1="$FIX/boot1-noisy-crlf.log" QSTUB_SERIAL_2="$FIX/boot2-noisy-crlf.log"
  export QSTUB_CONSOLE_1="$BATS_TEST_DIRNAME/../fixtures/vm-a/ports/console-noisy-crlf.log"
  run_runner
  echo "stderr: $stderr"
  [[ "$status" -eq 0 ]]
  expect_all_pass
  [[ "$output" != *bogus-decoy* ]]
}

# T95
@test "a duplicate result for a check is reported as a failure of that check" {
  export QSTUB_SERIAL_1="$FIX/boot1-duplicate-containers.log"
  run_runner
  [[ "$status" -eq 1 ]]
  command grep -qE '^FAIL containers: .*duplicate' <<<"$output"
  ! command grep -qx 'PASS containers' <<<"$output"
}

@test "a PASS followed by a FAIL for the same check is reported as a failure of that check" {
  export QSTUB_SERIAL_1="$FIX/boot1-contradicting-containers.log"
  run_runner
  [[ "$status" -eq 1 ]]
  command grep -qE '^FAIL containers: ' <<<"$output"
  ! command grep -qx 'PASS containers' <<<"$output"
}

@test "a result for an unknown check is reported as a failure and the exit status is 1" {
  export QSTUB_SERIAL_1="$FIX/boot1-unknown-check.log"
  run_runner
  [[ "$status" -eq 1 ]]
  command grep -qE '^FAIL bogus-check: .*unknown' <<<"$output"
}

# T96
@test "a silent hang times out naming boot 1, prints the last 50 serial lines, kills QEMU and returns within the timeout plus grace" {
  seq -f 'serial-line-%03g' 1 60 >"$TEST_ROOT/noise.log"
  unset QSTUB_SERIAL_1
  export QSTUB_CONSOLE_1="$TEST_ROOT/noise.log" QSTUB_MODE_1=hang VM_A_TIMEOUT=2
  local start=$SECONDS
  run_runner
  local elapsed=$((SECONDS - start))
  echo "stderr: $stderr"
  [[ "$status" -eq 1 ]]
  [[ "$elapsed" -le 12 ]]
  [[ "$stderr" == *"vm-a: timeout after 2s waiting for VM results (boot 1)"* ]]
  [[ "$stderr" == *serial-line-060* ]]
  [[ "$stderr" == *serial-line-011* ]]
  [[ "$stderr" != *serial-line-010* ]]
  qemu_dead 1
  ! command grep -q '^qemu-start 2' "$STUB_LOG"
}

@test "the --timeout option overrides VM_A_TIMEOUT" {
  export QSTUB_MODE_1=hang VM_A_TIMEOUT=100
  run_runner --timeout 2
  [[ "$status" -eq 1 ]]
  [[ "$stderr" == *"timeout after 2s"* ]]
  qemu_dead 1
}

# T97
@test "partial results followed by a hang keep their lines and the missing checks are FAIL no result" {
  export QSTUB_SERIAL_1="$FIX/boot1-partial.log" QSTUB_MODE_1=hang VM_A_TIMEOUT=2
  run_runner
  [[ "$status" -eq 1 ]]
  [[ "$stderr" == *"(boot 1)"* ]]
  [[ "${lines[0]}" == "PASS kernel-release" ]]
  [[ "${lines[2]}" == "PASS lsm-no-btf" ]]
  [[ "${lines[3]}" == "FAIL containers: no result" ]]
  [[ "${lines[9]}" == "FAIL hibernate-resume: no result" ]]
  qemu_dead 1
}

# T98
@test "QEMU exiting before DONE or HIBERNATE fails at once with its exit status and the serial tail" {
  export QSTUB_SERIAL_1="$FIX/boot1-partial.log" QSTUB_MODE_1=exit:3 VM_A_TIMEOUT=60
  local start=$SECONDS
  run_runner
  [[ "$status" -eq 1 ]]
  [[ $((SECONDS - start)) -le 10 ]]
  [[ "$stderr" == *"QEMU exited with status 3"* ]]
  [[ "$stderr" == *"VMTEST PASS lsm-no-btf"* ]]
  ! command grep -q '^qemu-start 2' "$STUB_LOG"
}

@test "QEMU exiting with status 0 after a kernel panic fails at once and shows the panic" {
  unset QSTUB_SERIAL_1
  export QSTUB_CONSOLE_1="$FIX/boot1-panic.log" QSTUB_MODE_1=exit:0 VM_A_TIMEOUT=60
  local start=$SECONDS
  run_runner
  [[ "$status" -eq 1 ]]
  [[ $((SECONDS - start)) -le 10 ]]
  [[ "$stderr" == *"QEMU exited with status 0"* ]]
  [[ "$stderr" == *"Kernel panic"* ]]
}

# T99
@test "a hang in boot 2 times out naming boot 2 and keeps the boot 1 results" {
  export QSTUB_MODE_2=hang VM_A_TIMEOUT=2
  run_runner
  [[ "$status" -eq 1 ]]
  [[ "$stderr" == *"vm-a: timeout after 2s waiting for VM results (boot 2)"* ]]
  [[ "${lines[8]}" == "PASS s2idle-resume" ]]
  [[ "${lines[9]}" == "FAIL hibernate-resume: no result" ]]
  qemu_dead 2
}

# T100
@test "a missing KVM device is a precondition failure with exit 2 and QEMU is never started" {
  export VM_A_KVM_DEVICE=/nonexistent/kvm
  run_runner
  [[ "$status" -eq 2 ]]
  [[ "$stderr" == *"/nonexistent/kvm"* ]]
  ! command grep -q '^qemu-start' "$STUB_LOG"
}

@test "a KVM device that is not writable is a precondition failure with exit 2" {
  [[ "$(id -u)" -ne 0 ]] || skip "root can write any file"
  chmod 444 "$TEST_ROOT/kvm"
  run_runner
  [[ "$status" -eq 2 ]]
  ! command grep -q '^qemu-start' "$STUB_LOG"
}

# T101
@test "--kernel-out beats VM_A_KERNEL_OUT and guix build is not called" {
  make_kernel_out "$TEST_ROOT/cli-out"
  run_runner --kernel-out "$TEST_ROOT/cli-out"
  [[ "$status" -eq 0 ]]
  [[ "$(arg_after 1 -kernel)" == "$TEST_ROOT/cli-out/bzImage" ]]
  ! command grep -q '^guix build' "$STUB_LOG"
}

@test "VM_A_KERNEL_OUT beats guix build" {
  export GUIX_STUB_BUILD_OUT="$TEST_ROOT/guix-out"
  make_kernel_out "$GUIX_STUB_BUILD_OUT"
  run_runner
  [[ "$status" -eq 0 ]]
  [[ "$(arg_after 1 -kernel)" == "$KOUT/bzImage" ]]
  ! command grep -q '^guix build' "$STUB_LOG"
}

@test "without CLI or environment the kernel comes from guix build of the package in the repository channel" {
  unset VM_A_KERNEL_OUT
  export GUIX_STUB_BUILD_OUT="$TEST_ROOT/guix-out"
  make_kernel_out "$GUIX_STUB_BUILD_OUT"
  run_runner
  echo "stderr: $stderr"
  [[ "$status" -eq 0 ]]
  [[ "$(arg_after 1 -kernel)" == "$GUIX_STUB_BUILD_OUT/bzImage" ]]
  command grep -q "^guix build -L $COPY/channel linux-thinkpad-p14s-gen1-amd\$" "$STUB_LOG"
}

@test "a kernel output without bzImage is a precondition failure naming bzImage" {
  rm "${KOUT:?}/bzImage"
  run_runner
  [[ "$status" -eq 2 ]]
  [[ "$stderr" == *bzImage* ]]
  ! command grep -q '^qemu-start' "$STUB_LOG"
}

@test "a kernel output without lib/modules is a precondition failure" {
  rm -r "${KOUT:?}/lib"
  run_runner
  [[ "$status" -eq 2 ]]
  ! command grep -q '^qemu-start' "$STUB_LOG"
}

@test "an initramfs from --initramfs or VM_A_INITRAMFS skips the generator" {
  cat >"$COPY/scripts/vm/make-initramfs.sh" <<'GEN'
#!/bin/sh
echo "generator called" >>"$STUB_LOG"
exit 1
GEN
  chmod +x "$COPY/scripts/vm/make-initramfs.sh"
  run_runner
  [[ "$status" -eq 0 ]]
  : >"$TEST_ROOT/cli.img"
  run_runner --initramfs "$TEST_ROOT/cli.img"
  [[ "$status" -eq 0 ]]
  [[ "$(arg_after 1 -initrd)" == "$TEST_ROOT/cli.img" ]]
  ! command grep -q 'generator called' "$STUB_LOG"
}

@test "without an initramfs the generator is called with --kernel-out and --out and its output is the initrd" {
  unset VM_A_INITRAMFS
  cat >"$COPY/scripts/vm/make-initramfs.sh" <<'GEN'
#!/bin/sh
echo "generator $*" >>"$STUB_LOG"
while [ $# -gt 0 ]; do
  [ "$1" = --out ] && out=$2
  shift
done
: >"$out"
GEN
  chmod +x "$COPY/scripts/vm/make-initramfs.sh"
  run_runner
  echo "stderr: $stderr"
  [[ "$status" -eq 0 ]]
  local gen out
  gen=$(command grep '^generator ' "$STUB_LOG")
  [[ "$gen" == *"--kernel-out $KOUT"* ]]
  out=${gen##*--out }
  out=${out%% *}
  [[ "$(arg_after 1 -initrd)" == "$out" ]]
  command grep -qx 'qemu-initrd yes' "$STUB_LOG"
}

# T102
@test "the workdir is removed after a successful run" {
  run_runner
  [[ "$status" -eq 0 ]]
  [[ -z "$(ls -A "$TMPDIR")" ]]
}

@test "the workdir is kept after a failure and its path is printed with the serial log inside" {
  export QSTUB_SERIAL_1="$FIX/boot1-fail-containers.log"
  run_runner
  [[ "$status" -eq 1 ]]
  local dirs=("$TMPDIR"/*)
  [[ ${#dirs[@]} -eq 1 && -d "${dirs[0]}" ]]
  [[ -f "${dirs[0]}/serial-boot1.log" ]]
  [[ "$stderr$output" == *"${dirs[0]}"* ]]
}
