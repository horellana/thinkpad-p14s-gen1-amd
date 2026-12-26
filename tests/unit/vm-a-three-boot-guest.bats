#!/usr/bin/env bats
# scripts/vm/guest-checks.sh, s2idle in its own boot (T88b, T88c): boot 3 runs
# only s2idle-resume, boot 1 no longer does. Run under sh against a fake root
# (VMTEST_ROOT) with the guest tool stubs of tests/stubs/guest/ first on PATH.
#
# Interface resolutions the script must follow (see the test report):
#  - boot 3: write "s2idle" to sys/power/mem_sleep, arm the RTC with
#    `rtcwake -m no ...`, print VMTEST SUSPEND, write "freeze" to
#    sys/power/state; once that write returns print VMTEST PASS s2idle-resume
#    (or VMTEST FAIL s2idle-resume: <detail> when it fails), then VMTEST DONE;
#  - a failure before the suspend (no s2idle in mem_sleep, rtcwake failing)
#    ends in FAIL s2idle-resume and DONE without writing the state;
#  - boot 3 runs no other check and calls no tool but rtcwake and modprobe of
#    rtc_cmos and button (the clock that wakes it, and the wake button), both
#    before rtcwake; a failing modprobe changes nothing;
#  - boot 1 never touches mem_sleep, never calls rtcwake and prints HIBERNATE
#    right after PASS usb-net.
# Order is observed through a fifo standing in for sys/power/state: the reader
# snapshots the guest stdout before it lets the guest's write go through.

bats_require_minimum_version 1.5.0

RELEASE=7.3.6-p14s-gen1-amd

setup() {
  load ../helpers/common
  common_setup
  R="$TEST_ROOT/root"
  GSTUB_DIR="$TEST_ROOT/gstub"
  mkdir -p "$GSTUB_DIR"
  export GSTUB_DIR GSTUB_LOG="$GSTUB_DIR/calls.log"
  : >"$GSTUB_LOG"
  make_root
  set_cmdline 3 "$RELEASE" 5
}

teardown() {
  common_teardown
}

make_root() {
  local d
  mkdir -p "$R"/{proc/sys/kernel,sys/kernel/security,sys/power,sys/class/rtc/rtc0} \
    "$R"/{sys/class/block/dm-0,sys/block/dm-0,sys/devices/usb1,dev/mapper,mnt,tmp,run}
  printf '%s\n' "$RELEASE" >"$R/proc/sys/kernel/osrelease"
  printf '%s\n' 'lockdown,capability,landlock,yama,integrity' >"$R/sys/kernel/security/lsm"
  printf '%s\n' 's2idle [deep]' >"$R/sys/power/mem_sleep"
  : >"$R/sys/power/state"
  : >"$R/sys/power/resume"
  : >"$R/sys/class/rtc/rtc0/wakealarm"
  printf '254:0\n' >"$R/sys/class/block/dm-0/dev"
  printf '254:0\n' >"$R/sys/block/dm-0/dev"
  : >"$R/dev/kvm"
  : >"$R/dev/nvme0n1"
  : >"$R/dev/nvme1n1"
  for d in uas usb-storage cdc_ether rndis_host; do
    mkdir -p "$R/sys/bus/usb/drivers/$d"
    : >"$R/sys/bus/usb/drivers/$d/bind"
    : >"$R/sys/bus/usb/drivers/$d/unbind"
    : >"$R/sys/bus/usb/drivers/$d/uevent"
  done
  bind_usb uas 1-1:1.0
  bind_usb usb-storage 1-2:1.0
  bind_usb cdc_ether 1-3:1.0
  add_usb_disk 1-1:1.0 sda
  add_usb_disk 1-2:1.0 sdb
}

bind_usb() {
  mkdir -p "$R/sys/devices/usb1/$2"
  ln -s "../../../../devices/usb1/$2" "$R/sys/bus/usb/drivers/$1/$2"
}

# add_usb_disk IFACE NAME: a block device below the USB interface IFACE, as the
# kernel exposes it: <iface>/hostN/targetN:0:0/N:0:0:0/block/NAME, with the
# sys/block/NAME symlink to it.
add_usb_disk() {
  local rel="devices/usb1/$1/host0/target0:0:0/0:0:0:0/block/$2"
  mkdir -p "$R/sys/$rel" "$R/sys/block"
  printf '8:0\n' >"$R/sys/$rel/dev"
  ln -s "../$rel" "$R/sys/block/$2"
}

set_cmdline() {
  local line="console=ttyS0 panic=-1 vmtest.boot=$1"
  [[ -z "$2" ]] || line+=" vmtest.release=$2"
  line+=" vmtest.check_timeout=$3"
  printf '%s\n' "$line" >"$R/proc/cmdline"
}

run_guest() {
  local shell=("$@") start=$SECONDS
  ((${#shell[@]})) || shell=(sh)
  export VMTEST_ROOT="$R"
  export PATH="$REPO_ROOT/tests/stubs/guest:$PATH"
  run --separate-stderr "${shell[@]}" "$REPO_ROOT/scripts/vm/guest-checks.sh"
  elapsed=$((SECONDS - start))
}

# run_guest_observed: run the guest with sys/power/state as a fifo. Leaves
#   $TEST_ROOT/out            the guest stdout
#   $TEST_ROOT/out.at-write   guest stdout when the guest opened the state file
#   $TEST_ROOT/mem.at-write   sys/power/mem_sleep at that moment
#   $TEST_ROOT/state.content  what the guest wrote to the state file
# and, through the rtcwake stub, $GSTUB_DIR/rtcwake.snapshot: the guest stdout
# when rtcwake was called.
run_guest_observed() {
  rm -f "$R/sys/power/state"
  mkfifo "$R/sys/power/state"
  export VMTEST_ROOT="$R"
  export PATH="$REPO_ROOT/tests/stubs/guest:$PATH"
  export GSTUB_RTCWAKE_SNAPSHOT="$TEST_ROOT/out"
  : >"$TEST_ROOT/out"
  (
    # Wait until the guest announced the suspend (and had time to block on
    # opening the state file), snapshot, and only then open the fifo for
    # reading, which lets the guest's write go through.
    n=0
    until command grep -q '^VMTEST SUSPEND$' "$TEST_ROOT/out" || ((n++ >= 50)); do sleep 0.1; done
    sleep 0.5
    cp "$TEST_ROOT/out" "$TEST_ROOT/out.at-write"
    cp "$R/sys/power/mem_sleep" "$TEST_ROOT/mem.at-write"
    cat <"$R/sys/power/state" >"$TEST_ROOT/state.content"
  ) &
  local reader=$!
  timeout 15 sh "$REPO_ROOT/scripts/vm/guest-checks.sh" >"$TEST_ROOT/out" 2>"$TEST_ROOT/err" </dev/null || true
  n=0
  while kill -0 "$reader" 2>/dev/null && ((n++ < 30)); do sleep 0.1; done
  kill "$reader" 2>/dev/null || true
  wait "$reader" 2>/dev/null || true
  echo "stderr: $(cat "$TEST_ROOT/err")"
}

# T88b
@test "boot 3 reports SUSPEND, PASS s2idle-resume and DONE and runs no other check" {
  run_guest
  echo "stderr: $stderr"
  [[ "$output" == $'VMTEST SUSPEND\nVMTEST PASS s2idle-resume\nVMTEST DONE' ]]
  [[ "$(cat "$R/sys/power/state")" == freeze ]]
  [[ "$(cat "$R/sys/power/mem_sleep")" == s2idle ]]
  [[ -s "$GSTUB_LOG" ]]
  ! command grep -Evq '^(rtcwake |modprobe( -[a-z]+)* (rtc_cmos|button)$)' "$GSTUB_LOG"
}

# line_of PATTERN: number of the first guest tool call that matches.
line_of() {
  command grep -En -- "$1" "$GSTUB_LOG" | head -n1 | cut -d: -f1
}

# assert_modules_before_rtcwake: rtc_cmos and button were loaded, then rtcwake.
assert_modules_before_rtcwake() {
  local mod at wake
  cat "$GSTUB_LOG"
  wake=$(line_of '^rtcwake ')
  [[ -n "$wake" ]]
  for mod in rtc_cmos button; do
    at=$(line_of "^modprobe( -[a-z]+)* $mod\$")
    [[ -n "$at" ]] || { echo "no modprobe of $mod"; return 1; }
    ((at < wake)) || { echo "$mod loaded after rtcwake"; return 1; }
  done
}

@test "CM-T18 boot 3 loads rtc_cmos and button before it arms the clock" {
  run_guest
  echo "stderr: $stderr"
  assert_modules_before_rtcwake
}

@test "CM-T18 boot 3 still suspends and passes when every modprobe fails" {
  export GSTUB_MODPROBE_MODE=fail
  run_guest
  echo "stderr: $stderr"
  [[ "$output" == $'VMTEST SUSPEND\nVMTEST PASS s2idle-resume\nVMTEST DONE' ]]
  [[ "$(cat "$R/sys/power/state")" == freeze ]]
  assert_modules_before_rtcwake
}

@test "boot 3 arms the RTC with rtcwake -m no after selecting s2idle and before announcing the suspend" {
  run_guest_observed
  [[ -f "$GSTUB_DIR/rtcwake.snapshot" ]]
  command grep -qE '^rtcwake .*-m no( |$)' "$GSTUB_LOG"
  ! command grep -qE '^rtcwake .*-m (freeze|mem|disk|standby)' "$GSTUB_LOG"
  # nothing was announced yet when rtcwake ran
  [[ ! -s "$GSTUB_DIR/rtcwake.snapshot" ]]
}

@test "boot 3 prints SUSPEND before it writes freeze and the PASS only after the write returned" {
  run_guest_observed
  [[ "$(cat "$TEST_ROOT/state.content")" == freeze ]]
  [[ "$(cat "$TEST_ROOT/out.at-write")" == "VMTEST SUSPEND" ]]
  [[ "$(cat "$TEST_ROOT/mem.at-write")" == s2idle ]]
  [[ "$(cat "$TEST_ROOT/out")" == $'VMTEST SUSPEND\nVMTEST PASS s2idle-resume\nVMTEST DONE' ]]
}

@test "a failing state write reports SUSPEND, FAIL s2idle-resume with a detail and DONE" {
  rm "$R/sys/power/state"
  mkdir "$R/sys/power/state"
  run_guest
  echo "stderr: $stderr"
  mapfile -t lines <<<"$output"
  [[ ${#lines[@]} -eq 3 ]]
  [[ "${lines[0]}" == "VMTEST SUSPEND" ]]
  [[ "${lines[1]}" == "VMTEST FAIL s2idle-resume: "?* ]]
  [[ "${lines[2]}" == "VMTEST DONE" ]]
}

@test "a failing rtcwake in boot 3 fails s2idle-resume with the tool message and never writes the state" {
  export GSTUB_RTCWAKE_MODE=fail GSTUB_RTCWAKE_MSG='rtcwake-boom'
  run_guest
  echo "stderr: $stderr"
  [[ "$output" == *"VMTEST FAIL s2idle-resume: "*rtcwake-boom* ]]
  [[ "$output" != *"VMTEST PASS"* ]]
  [[ "${output##*$'\n'}" == "VMTEST DONE" ]]
  [[ ! -s "$R/sys/power/state" ]]
}

@test "a kernel without s2idle in mem_sleep fails s2idle-resume naming s2idle without suspending" {
  printf 'deep\n' >"$R/sys/power/mem_sleep"
  run_guest
  echo "stderr: $stderr"
  [[ "$output" == *"VMTEST FAIL s2idle-resume: "*s2idle* ]]
  [[ "$output" != *"VMTEST PASS"* ]]
  [[ "${output##*$'\n'}" == "VMTEST DONE" ]]
  [[ ! -s "$R/sys/power/state" ]]
  ! command grep -q '^rtcwake' "$GSTUB_LOG"
}

@test "boot 3 gives the same sequence under busybox ash when BUSYBOX is set" {
  [[ -n "${BUSYBOX:-}" ]] || skip "BUSYBOX is not set (path to a busybox binary)"
  run_guest "$BUSYBOX" ash
  echo "stderr: $stderr"
  [[ "$output" == $'VMTEST SUSPEND\nVMTEST PASS s2idle-resume\nVMTEST DONE' ]]
}

# T88c
@test "boot 1 prints HIBERNATE right after the eight checks and never runs s2idle" {
  set_cmdline 1 "$RELEASE" 5
  run_guest
  echo "stderr: $stderr"
  mapfile -t lines <<<"$output"
  local checks=(kernel-release luks-ext4-nvme lsm-no-btf containers nested-kvm
    removable-fs usb-storage usb-net) i
  for i in "${!checks[@]}"; do
    [[ "${lines[i]}" == "VMTEST PASS ${checks[i]}" ]] || { echo "line $i: [${lines[i]}]"; false; }
  done
  [[ "${lines[8]}" == "VMTEST HIBERNATE" ]]
  [[ "${lines[9]}" == "VMTEST PASS hibernate-resume" ]]
  [[ "${lines[10]}" == "VMTEST DONE" ]]
  [[ ${#lines[@]} -eq 11 ]]
  [[ "$output" != *s2idle-resume* && "$output" != *SUSPEND* ]]
  [[ "$(cat "$R/sys/power/state")" == disk ]]
}

@test "boot 1 leaves mem_sleep alone and does not call rtcwake" {
  set_cmdline 1 "$RELEASE" 5
  run_guest
  [[ "$(cat "$R/sys/power/mem_sleep")" == 's2idle [deep]' ]]
  ! command grep -q '^rtcwake' "$GSTUB_LOG"
}

@test "a hibernation write failure in boot 1 still ends with HIBERNATE, FAIL hibernate-resume and DONE after the eight checks" {
  set_cmdline 1 "$RELEASE" 5
  rm "$R/sys/power/state"
  mkdir "$R/sys/power/state"
  run_guest
  mapfile -t lines <<<"$output"
  [[ ${#lines[@]} -eq 11 ]]
  [[ "${lines[8]}" == "VMTEST HIBERNATE" ]]
  [[ "${lines[9]}" == "VMTEST FAIL hibernate-resume: "?* ]]
  [[ "${lines[10]}" == "VMTEST DONE" ]]
}
