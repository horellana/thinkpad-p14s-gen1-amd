#!/usr/bin/env bats
# scripts/vm/guest-checks.sh: NVMe probing is asynchronous, so nvme0/nvme1 do
# not reliably map to the data/swap disks. The guest picks each disk by the
# serial in $VMTEST_ROOT/sys/class/nvme/<ctrl>/serial (vmtest-data,
# vmtest-swap) and uses /dev/<ctrl>n1. The fake roots here have the
# controllers swapped: nvme0 is the swap disk, nvme1 the data disk.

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
  set_cmdline 1
}

teardown() {
  common_teardown
}

make_root() {
  local d
  mkdir -p "$R"/{proc/sys/kernel,sys/kernel/security,sys/power,sys/class/rtc/rtc0} \
    "$R"/{sys/class/block/dm-0,sys/block/dm-0,sys/devices/usb1,dev/mapper,mnt,tmp,run} \
    "$R"/sys/class/nvme/{nvme0,nvme1}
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
  printf 'vmtest-swap\n' >"$R/sys/class/nvme/nvme0/serial"
  printf 'vmtest-data\n' >"$R/sys/class/nvme/nvme1/serial"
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
# kernel exposes it, with the sys/block/NAME symlink (boot 1 waits for the USB
# disks before it hibernates).
add_usb_disk() {
  local rel="devices/usb1/$1/host0/target0:0:0/0:0:0:0/block/$2"
  mkdir -p "$R/sys/$rel" "$R/sys/block"
  printf '8:0\n' >"$R/sys/$rel/dev"
  ln -s "../$rel" "$R/sys/block/$2"
}

set_cmdline() {
  printf 'console=ttyS0 panic=-1 vmtest.boot=%s vmtest.release=%s vmtest.check_timeout=5\n' \
    "$1" "$RELEASE" >"$R/proc/cmdline"
}

run_guest() {
  export VMTEST_ROOT="$R"
  export PATH="$REPO_ROOT/tests/stubs/guest:$PATH"
  run --separate-stderr sh "$REPO_ROOT/scripts/vm/guest-checks.sh"
}

# cs_lines SUBCOMMAND: logged cryptsetup calls with that subcommand.
cs_lines() { command grep "^cryptsetup $1 " "$GSTUB_LOG"; }

@test "boot 1 formats and opens the disk with serial vmtest-data for luks-ext4-nvme" {
  run_guest
  echo "stderr: $stderr"
  [[ "$output" == *"VMTEST PASS luks-ext4-nvme"* ]]
  cs_lines luksFormat | command grep -q "$R/dev/nvme1n1\$"
  cs_lines open | command grep -q "$R/dev/nvme1n1 vmtest-data\$"
}

@test "boot 1 never touches the vmtest-swap disk for luks-ext4-nvme" {
  run_guest
  # the first luksFormat/open pair belongs to the data check
  [[ "$(cs_lines luksFormat | head -n 1)" == *"$R/dev/nvme1n1" ]]
  [[ "$(cs_lines open | head -n 1)" == *"$R/dev/nvme1n1 vmtest-data" ]]
}

@test "boot 1 sets up the hibernation swap on the disk with serial vmtest-swap" {
  run_guest
  echo "stderr: $stderr"
  [[ "$output" == *"VMTEST PASS hibernate-resume"* ]]
  cs_lines luksFormat | command grep -q "$R/dev/nvme0n1\$"
  cs_lines open | command grep -q "$R/dev/nvme0n1 vmtest-swap\$"
  [[ "$(cs_lines luksFormat | tail -n 1)" == *"$R/dev/nvme0n1" ]]
}

@test "boot 2 opens the disk with serial vmtest-swap" {
  set_cmdline 2
  run_guest
  echo "stderr: $stderr"
  cs_lines open | command grep -q "$R/dev/nvme0n1 vmtest-swap\$"
  ! cs_lines open | command grep -q "nvme1n1"
}

@test "a missing vmtest-data serial fails luks-ext4-nvme naming the serial" {
  printf 'other-disk\n' >"$R/sys/class/nvme/nvme1/serial"
  run_guest
  echo "stderr: $stderr"
  [[ "$output" == *"VMTEST FAIL luks-ext4-nvme: "*vmtest-data* ]]
}

@test "a missing sys/class/nvme entry for vmtest-data fails luks-ext4-nvme naming the serial" {
  rm -rf "$R/sys/class/nvme/nvme1"
  run_guest
  echo "stderr: $stderr"
  [[ "$output" == *"VMTEST FAIL luks-ext4-nvme: "*vmtest-data* ]]
}
