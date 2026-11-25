#!/usr/bin/env bats
# scripts/vm/guest-checks.sh (T80-T89): the checks that run inside the level A
# guest. The script is run under sh against a fake root tree (VMTEST_ROOT) and
# with stub guest tools from tests/stubs/guest/ first on PATH.
#
# Interface resolutions the script must follow (see the test report):
#  - the kernel release is read from $VMTEST_ROOT/proc/sys/kernel/osrelease;
#  - devices are plain files in the fake root, so the script must test them
#    with -e, never -b: dev/nvme0n1 (data disk), dev/nvme1n1 (swap disk),
#    dev/kvm; the swap mapping is named vmtest-swap;
#  - USB driver binding is read from sys/bus/usb/drivers/<driver>/<iface>
#    (entries whose name contains ":" are interfaces);
#  - s2idle runs in boot 3 only (vm-a-three-boot-guest.bats); boot 1 runs
#    the first eight checks and then the hibernation flow;
#  - USB disks: the block device of a USB interface appears as
#    sys/devices/usb1/<iface>/host0/target0:0:0/0:0:0:0/block/<name> with a
#    symlink sys/block/<name> to it (see add_usb_disk, vm-a-usb-settle.bats);
#  - hibernation: write "disk" to sys/power/state; boot 2 writes the maj:min
#    found in sys/class/block/dm-0/dev (or sys/block/dm-0/dev) to
#    sys/power/resume;
#  - tools the script may call: modprobe cryptsetup mkfs.ext4 mkfs.exfat
#    mkfs.vfat mkfs.ntfs mkisofs mount umount unshare ip nft rtcwake mkswap
#    swapon plus coreutils/sed/grep; filesystem types passed to mount are
#    exfat, vfat, ntfs3, iso9660 and overlay;
#  - a tool that fails or hangs makes only its own check FAIL; the detail
#    contains the first line of the tool's message (or "timed out").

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
  set_cmdline 1 "$RELEASE" 5
}

teardown() {
  common_teardown
}

# make_root: a healthy fake guest root under $R.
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

# bind_usb DRIVER IFACE: make IFACE appear bound to DRIVER, as sysfs does.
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

# set_cmdline BOOT RELEASE CHECK_TIMEOUT (RELEASE empty: omit the parameter)
set_cmdline() {
  local line="console=ttyS0 panic=-1 vmtest.boot=$1"
  [[ -z "$2" ]] || line+=" vmtest.release=$2"
  line+=" vmtest.check_timeout=$3"
  printf '%s\n' "$line" >"$R/proc/cmdline"
}

# run_guest [SHELL...]: run the guest script (stdout in $output, stderr in
# $stderr, elapsed whole seconds in $elapsed).
run_guest() {
  local shell=("$@") start=$SECONDS
  ((${#shell[@]})) || shell=(sh)
  export VMTEST_ROOT="$R"
  export PATH="$REPO_ROOT/tests/stubs/guest:$PATH"
  run --separate-stderr "${shell[@]}" "$REPO_ROOT/scripts/vm/guest-checks.sh"
  elapsed=$((SECONDS - start))
}

# assert_protocol: every stdout line is a protocol line.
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

# assert_boot1 [FAILED_CHECK]: stdout is the boot 1 sequence; FAILED_CHECK (if
# given) is a FAIL line with a detail (left in $detail), all others PASS; then
# HIBERNATE, PASS hibernate-resume, DONE.
assert_boot1() {
  local fail=${1:-} c i=0 lines
  detail=''
  assert_protocol
  mapfile -t lines <<<"$output"
  for c in "${CHECKS[@]}"; do
    if [[ "$c" == "$fail" ]]; then
      [[ "${lines[i]}" == "VMTEST FAIL $c: "?* ]] || { echo "line $i: want FAIL $c, got [${lines[i]}]"; return 1; }
      detail=${lines[i]#"VMTEST FAIL $c: "}
    else
      [[ "${lines[i]}" == "VMTEST PASS $c" ]] || { echo "line $i: want PASS $c, got [${lines[i]}]"; return 1; }
    fi
    i=$((i + 1))
  done
  [[ "${lines[i]}" == "VMTEST HIBERNATE" ]] || { echo "line $i: want HIBERNATE, got [${lines[i]}]"; return 1; }
  [[ "${lines[i + 1]}" == "VMTEST PASS hibernate-resume" ]] || { echo "want PASS hibernate-resume, got [${lines[i + 1]}]"; return 1; }
  [[ "${lines[i + 2]}" == "VMTEST DONE" ]] || { echo "want DONE, got [${lines[i + 2]}]"; return 1; }
  [[ ${#lines[@]} -eq $((i + 3)) ]] || { echo "extra output lines"; return 1; }
}

# T80
@test "healthy guest on boot 1 reports eight PASS lines in order, HIBERNATE, PASS hibernate-resume and DONE" {
  run_guest
  echo "stderr: $stderr"
  assert_boot1
  [[ "$(cat "$R/sys/power/state")" == disk ]]
  command grep -q '^modprobe .*dm[-_]crypt' "$GSTUB_LOG"
  command grep -q '^cryptsetup ' "$GSTUB_LOG"
  command grep -q '^mkfs\.ext4 ' "$GSTUB_LOG"
}

# T81
@test "a failing modprobe dm_crypt fails luks-ext4-nvme naming dm_crypt while the remaining checks still run" {
  export GSTUB_MODPROBE_FAIL_MATCH='dm[-_]crypt' GSTUB_MODPROBE_MSG='modprobe: failed'
  run_guest
  echo "stderr: $stderr"
  assert_protocol
  mapfile -t lines <<<"$output"
  [[ "${lines[0]}" == "VMTEST PASS kernel-release" ]]
  [[ "${lines[1]}" =~ ^VMTEST\ FAIL\ luks-ext4-nvme:\ .*dm[-_]crypt ]]
  local i=2 c
  for c in lsm-no-btf containers nested-kvm removable-fs usb-storage usb-net; do
    [[ "${lines[i]}" == "VMTEST PASS $c" ]] || { echo "line $i: want PASS $c, got [${lines[i]}]"; false; }
    i=$((i + 1))
  done
  # the hibernation swap also needs dm_crypt, so its verdict is not pinned here
  [[ "${lines[-1]}" == "VMTEST DONE" ]]
  [[ "$output" == *"VMTEST HIBERNATE"* || "$output" == *"VMTEST FAIL hibernate-resume: "* ]]
}

# T82
@test "a kernel release mismatch fails kernel-release showing the expected and the actual release" {
  printf '7.3.5-gnu\n' >"$R/proc/sys/kernel/osrelease"
  run_guest
  assert_boot1 kernel-release
  [[ "$detail" == *"7.3.5-gnu"* ]]
  [[ "$detail" == *"$RELEASE"* ]]
}

@test "an LSM list containing selinux fails lsm-no-btf naming selinux" {
  printf '%s\n' 'lockdown,capability,landlock,yama,selinux' >"$R/sys/kernel/security/lsm"
  run_guest
  assert_boot1 lsm-no-btf
  [[ "$detail" == *selinux* ]]
}

@test "a present /sys/kernel/btf/vmlinux fails lsm-no-btf naming BTF" {
  mkdir -p "$R/sys/kernel/btf"
  : >"$R/sys/kernel/btf/vmlinux"
  run_guest
  assert_boot1 lsm-no-btf
  [[ "${detail,,}" == *btf* ]]
}

@test "a failing nft fails containers naming nft" {
  export GSTUB_NFT_MODE=fail GSTUB_NFT_MSG='nft: boom'
  run_guest
  assert_boot1 containers
  [[ "$detail" == *nft* ]]
}

@test "a failing overlay mount fails containers naming overlay" {
  export GSTUB_MOUNT_FAIL_MATCH=overlay GSTUB_MOUNT_MSG='mount: boom'
  run_guest
  assert_boot1 containers
  [[ "$detail" == *overlay* ]]
}

@test "a failing unshare fails containers naming unshare" {
  export GSTUB_UNSHARE_MODE=fail GSTUB_UNSHARE_MSG='unshare: boom'
  run_guest
  assert_boot1 containers
  [[ "$detail" == *unshare* ]]
}

@test "a failing veth creation fails containers naming veth" {
  export GSTUB_IP_FAIL_MATCH=veth GSTUB_IP_MSG='ip: boom'
  run_guest
  assert_boot1 containers
  [[ "$detail" == *veth* ]]
}

@test "a failing bridge creation fails containers naming bridge" {
  export GSTUB_IP_FAIL_MATCH=bridge GSTUB_IP_MSG='ip: boom'
  run_guest
  assert_boot1 containers
  [[ "$detail" == *bridge* ]]
}

@test "a failing modprobe br_netfilter fails containers naming br_netfilter" {
  export GSTUB_MODPROBE_FAIL_MATCH='br[-_]netfilter' GSTUB_MODPROBE_MSG='modprobe: boom'
  run_guest
  assert_boot1 containers
  [[ "$detail" =~ br[-_]netfilter ]]
}

@test "a missing /dev/kvm fails nested-kvm naming kvm" {
  rm "$R/dev/kvm"
  run_guest
  assert_boot1 nested-kvm
  [[ "$detail" == *kvm* ]]
}

@test "a failing ntfs3 mount fails removable-fs naming ntfs3" {
  export GSTUB_MOUNT_FAIL_MATCH=ntfs3 GSTUB_MOUNT_MSG='mount: boom'
  run_guest
  assert_boot1 removable-fs
  [[ "$detail" == *ntfs3* ]]
}

@test "a USB disk bound to usb-storage instead of uas fails usb-storage naming uas" {
  rm "$R/sys/bus/usb/drivers/uas/1-1:1.0"
  bind_usb usb-storage 1-1:1.0
  run_guest
  echo "stderr: $stderr"
  assert_protocol
  mapfile -t lines <<<"$output"
  local i
  for i in 0 1 2 3 4 5; do
    [[ "${lines[i]}" == "VMTEST PASS ${CHECKS[i]}" ]] || { echo "line $i: want PASS ${CHECKS[i]}, got [${lines[i]}]"; false; }
  done
  [[ "${lines[6]}" == "VMTEST FAIL usb-storage: "?* ]]
  [[ "${lines[6]}" == *uas* ]]
  # no disk is left under a uas-bound interface, so the hibernation does not
  # start (see vm-a-usb-settle.bats)
  [[ "${lines[-1]}" == "VMTEST DONE" ]]
}

@test "a USB network device bound to rndis_host instead of cdc_ether fails usb-net naming cdc_ether" {
  rm "$R/sys/bus/usb/drivers/cdc_ether/1-3:1.0"
  bind_usb rndis_host 1-3:1.0
  run_guest
  assert_boot1 usb-net
  [[ "$detail" == *cdc_ether* ]]
}

# T83
@test "a release with an extra suffix fails kernel-release because the comparison is exact" {
  printf '%s-x\n' "$RELEASE" >"$R/proc/sys/kernel/osrelease"
  run_guest
  assert_boot1 kernel-release
  [[ "$detail" == *"$RELEASE-x"* ]]
}

@test "a command line without vmtest.release fails kernel-release naming the parameter" {
  set_cmdline 1 '' 5
  run_guest
  assert_boot1 kernel-release
  [[ "$detail" == *vmtest.release* ]]
}

# T84
@test "a hung tool is killed after the check timeout and the later checks still run" {
  set_cmdline 1 "$RELEASE" 1
  export GSTUB_MKFS_EXT4_MODE=hang
  run_guest
  echo "stderr: $stderr"
  assert_boot1 luks-ext4-nvme
  [[ "$detail" == *"timed out"* ]]
  [[ "$elapsed" -le 15 ]]
  [[ -f "$GSTUB_DIR/hang-mkfs.ext4.pid" ]]
  local pid state='' n
  pid=$(cat "$GSTUB_DIR/hang-mkfs.ext4.pid")
  for n in 1 2 3 4 5 6 7 8 9 10; do
    state=$(sed -n 's/^State:[[:space:]]*\(.\).*/\1/p' "/proc/$pid/status" 2>/dev/null || true)
    [[ -z "$state" || "$state" == Z ]] && break
    sleep 0.2
  done
  [[ -z "$state" || "$state" == Z ]]
}

# T85
@test "a multi-line tool error is collapsed so every output line follows the protocol" {
  export GSTUB_MKFS_EXT4_MODE=fail
  GSTUB_MKFS_EXT4_MSG=$'line-one\nline-two\nVMTEST PASS luks-ext4-nvme\n\tindented\r\nVMTEST DONE'
  export GSTUB_MKFS_EXT4_MSG
  run_guest
  assert_boot1 luks-ext4-nvme
  [[ "$detail" == *line-one* ]]
}

# T86
@test "a failing hibernation write reports FAIL hibernate-resume and DONE after HIBERNATE" {
  rm "$R/sys/power/state"
  mkdir "$R/sys/power/state"
  run_guest
  assert_protocol
  mapfile -t lines <<<"$output"
  local n=${#lines[@]}
  [[ "$n" -eq 11 ]]
  [[ "${lines[8]}" == "VMTEST HIBERNATE" ]]
  [[ "${lines[9]}" == "VMTEST FAIL hibernate-resume: "?* ]]
  [[ "${lines[10]}" == "VMTEST DONE" ]]
}

# T87
@test "boot 2 writes the swap device number to sys/power/resume and reports that nothing was resumed" {
  set_cmdline 2 "$RELEASE" 5
  run_guest
  echo "stderr: $stderr"
  [[ "$output" == $'VMTEST FAIL hibernate-resume: no hibernation image was resumed\nVMTEST DONE' ]]
  [[ "$(cat "$R/sys/power/resume")" == 254:0 ]]
  command grep -q '^cryptsetup .*vmtest-swap' "$GSTUB_LOG"
  ! command grep -qE '^(mkfs\.|unshare|nft|ip|rtcwake|mkisofs)' "$GSTUB_LOG"
}

# T88: moved to boot 3, see vm-a-three-boot-guest.bats

# T89
@test "guest-checks.sh is a POSIX sh script that shellcheck -s sh accepts" {
  [[ -f "$REPO_ROOT/scripts/vm/guest-checks.sh" ]]
  [[ "$(head -n1 "$REPO_ROOT/scripts/vm/guest-checks.sh")" == '#!/bin/sh' ]]
  run shellcheck -s sh "$REPO_ROOT/scripts/vm/guest-checks.sh"
  echo "$output"
  [[ "$status" -eq 0 ]]
}

@test "the healthy boot 1 sequence is the same under busybox ash when BUSYBOX is set" {
  [[ -n "${BUSYBOX:-}" ]] || skip "BUSYBOX is not set (path to a busybox binary)"
  run_guest "$BUSYBOX" ash
  echo "stderr: $stderr"
  assert_boot1
}
