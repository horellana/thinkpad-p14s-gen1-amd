#!/usr/bin/env bats
# scripts/vm/guest-checks.sh, USB disks settled before the hibernation (T149-T155).
# Boot 1 hibernated while the usb-storage disk was still being probed and hung.
# Before it prints HIBERNATE, boot 1 waits (bounded by vmtest.check_timeout) for
# a block device below an interface bound to uas AND one below an interface
# bound to usb-storage. Run under sh against a fake root (VMTEST_ROOT) with the
# guest tool stubs of tests/stubs/guest/ first on PATH.
#
# Interface resolutions the script must follow (see the test report):
#  - the fake root has the kernel's layout: the block device NAME of a USB
#    interface is the directory
#    sys/devices/usb1/<iface>/host0/target0:0:0/0:0:0:0/block/NAME and
#    sys/block/NAME is a symlink to it; an interface counts for a driver when
#    it is listed as sys/bus/usb/drivers/<driver>/<iface>;
#  - when a disk is missing at the end of the wait the output of boot 1 is the
#    eight checks as usual (a bound interface without a disk passes usb-storage),
#    then one "VMTEST FAIL hibernate-resume: <detail>" naming the driver(s)
#    whose disk is missing (uas and/or usb-storage), then VMTEST DONE; no
#    VMTEST HIBERNATE and nothing written to sys/power/state;
#  - boots 2 and 3 never wait for USB disks.

bats_require_minimum_version 1.5.0

CHECKS=(kernel-release luks-ext4-nvme lsm-no-btf containers nested-kvm
  removable-fs usb-storage usb-net)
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
  set_cmdline 1 "$RELEASE" 2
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

# add_usb_disk IFACE NAME: a block device below the USB interface IFACE.
add_usb_disk() {
  local rel="devices/usb1/$1/host0/target0:0:0/0:0:0:0/block/$2"
  mkdir -p "$R/sys/$rel" "$R/sys/block"
  printf '8:0\n' >"$R/sys/$rel/dev"
  ln -s "../$rel" "$R/sys/block/$2"
}

# remove_usb_disk IFACE NAME: the disk disappears (or never appeared).
remove_usb_disk() {
  rm -rf "${R:?}/sys/devices/usb1/$1/host0" "${R:?}/sys/block/$2"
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

assert_protocol() {
  local line
  [[ -n "$output" ]] || { echo "no output; stderr: $stderr"; return 1; }
  while IFS= read -r line; do
    [[ "$line" =~ ^VMTEST\ (PASS\ [a-z0-9-]+|FAIL\ [a-z0-9-]+:\ [^[:cntrl:]]+|HIBERNATE|DONE)$ ]] || {
      echo "not a protocol line: [$line]"
      return 1
    }
  done <<<"$output"
}

# assert_boot1_healthy: the eight PASS lines, HIBERNATE, PASS hibernate-resume, DONE.
assert_boot1_healthy() {
  local c i=0 lines
  assert_protocol
  mapfile -t lines <<<"$output"
  for c in "${CHECKS[@]}"; do
    [[ "${lines[i]}" == "VMTEST PASS $c" ]] || { echo "line $i: want PASS $c, got [${lines[i]}]"; return 1; }
    i=$((i + 1))
  done
  [[ "${lines[i]}" == "VMTEST HIBERNATE" ]] || { echo "line $i: want HIBERNATE, got [${lines[i]}]"; return 1; }
  [[ "${lines[i + 1]}" == "VMTEST PASS hibernate-resume" ]] || { echo "want PASS hibernate-resume, got [${lines[i + 1]}]"; return 1; }
  [[ "${lines[i + 2]}" == "VMTEST DONE" ]] || { echo "want DONE, got [${lines[i + 2]}]"; return 1; }
  [[ ${#lines[@]} -eq $((i + 3)) ]] || { echo "extra output lines"; return 1; }
}

# assert_no_hibernation: the eight checks passed, then exactly one FAIL
# hibernate-resume (its detail is left in $detail) and DONE; no HIBERNATE, no
# write to sys/power/state, and the wait was bounded by the check timeout.
assert_no_hibernation() {
  local c i=0 lines
  assert_protocol
  mapfile -t lines <<<"$output"
  for c in "${CHECKS[@]}"; do
    [[ "${lines[i]}" == "VMTEST PASS $c" ]] || { echo "line $i: want PASS $c, got [${lines[i]}]"; return 1; }
    i=$((i + 1))
  done
  [[ "${lines[i]}" == "VMTEST FAIL hibernate-resume: "?* ]] || { echo "line $i: want FAIL hibernate-resume, got [${lines[i]}]"; return 1; }
  detail=${lines[i]#"VMTEST FAIL hibernate-resume: "}
  [[ "${lines[i + 1]}" == "VMTEST DONE" ]] || { echo "want DONE, got [${lines[i + 1]}]"; return 1; }
  [[ ${#lines[@]} -eq $((i + 2)) ]] || { echo "unexpected output lines"; return 1; }
  [[ "$output" != *HIBERNATE* ]]
  [[ ! -s "$R/sys/power/state" ]] || { echo "sys/power/state was written"; return 1; }
  [[ "$elapsed" -le 9 ]] || { echo "took ${elapsed}s with check_timeout=2"; return 1; }
}

# T149
@test "a missing usb-storage disk fails hibernate-resume naming usb-storage, prints DONE, does not hibernate and stays within the check timeout" {
  remove_usb_disk 1-2:1.0 sdb
  run_guest
  echo "stderr: $stderr"
  assert_no_hibernation
  [[ "$detail" == *usb-storage* ]]
}

# T150
@test "a missing uas disk fails hibernate-resume naming uas only" {
  remove_usb_disk 1-1:1.0 sda
  run_guest
  echo "stderr: $stderr"
  assert_no_hibernation
  [[ "$detail" == *uas* ]]
  [[ "$detail" != *usb-storage* ]]
}

# T151
@test "with both USB disks missing the failure names uas and usb-storage" {
  remove_usb_disk 1-1:1.0 sda
  remove_usb_disk 1-2:1.0 sdb
  run_guest
  echo "stderr: $stderr"
  assert_no_hibernation
  [[ "$detail" == *uas* ]]
  [[ "$detail" == *usb-storage* ]]
}

# T152
@test "a block device that is not below a usb-storage-bound interface does not count for usb-storage" {
  remove_usb_disk 1-2:1.0 sdb
  # a disk below the USB network interface, and one that is not below any
  # USB interface at all
  add_usb_disk 1-3:1.0 sdc
  mkdir -p "$R/sys/block/sdd"
  printf '8:48\n' >"$R/sys/block/sdd/dev"
  run_guest
  echo "stderr: $stderr"
  assert_no_hibernation
  [[ "$detail" == *usb-storage* ]]
  [[ "$detail" != *uas* ]]
}

# T153
@test "a usb-storage disk that shows up after about a second is waited for and the hibernation goes ahead" {
  remove_usb_disk 1-2:1.0 sdb
  set_cmdline 1 "$RELEASE" 8
  (
    sleep 1
    add_usb_disk 1-2:1.0 sdb
  ) >/dev/null 2>&1 &
  run_guest
  wait
  echo "stderr: $stderr"
  assert_boot1_healthy
  [[ "$(cat "$R/sys/power/state")" == disk ]]
}

# T154
@test "boot 2 does not wait for USB disks" {
  remove_usb_disk 1-1:1.0 sda
  remove_usb_disk 1-2:1.0 sdb
  set_cmdline 2 "$RELEASE" 8
  run_guest
  echo "stderr: $stderr"
  [[ "$output" == $'VMTEST FAIL hibernate-resume: no hibernation image was resumed\nVMTEST DONE' ]]
  [[ "$elapsed" -le 4 ]]
}

@test "boot 3 does not wait for USB disks" {
  remove_usb_disk 1-1:1.0 sda
  remove_usb_disk 1-2:1.0 sdb
  set_cmdline 3 "$RELEASE" 8
  run_guest
  echo "stderr: $stderr"
  [[ "$output" == $'VMTEST SUSPEND\nVMTEST PASS s2idle-resume\nVMTEST DONE' ]]
  [[ "$elapsed" -le 4 ]]
}

# T155
@test "a missing usb-storage disk gives the same result under busybox ash when BUSYBOX is set" {
  [[ -n "${BUSYBOX:-}" ]] || skip "BUSYBOX is not set (path to a busybox binary)"
  remove_usb_disk 1-2:1.0 sdb
  run_guest "$BUSYBOX" ash
  echo "stderr: $stderr"
  assert_no_hibernation
  [[ "$detail" == *usb-storage* ]]
}
