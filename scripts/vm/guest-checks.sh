#!/bin/sh
# Level A guest checks: run by /init inside the QEMU guest (also runnable under
# a fake root for tests). Every path is prefixed by ${VMTEST_ROOT:-}; tools come
# from PATH. Kernel command line parameters (from $ROOT/proc/cmdline):
#   vmtest.boot=1|2|3          boot 1 runs the checks and hibernates, boot 2 tries
#                              to resume, boot 3 runs only s2idle-resume
#   vmtest.release=<release>   expected `uname -r`
#   vmtest.check_timeout=<s>   per-tool timeout (default 120)
# stdout carries only protocol lines:
#   VMTEST PASS <check> | VMTEST FAIL <check>: <detail> | VMTEST HIBERNATE | VMTEST SUSPEND |
#   VMTEST DONE
# A failing check never stops the later ones; diagnostics go to stderr.

ROOT=${VMTEST_ROOT:-}
PASSPHRASE=vmtest-passphrase
MAX_DETAIL=200

# --- command line ------------------------------------------------------------

BOOT=1
RELEASE=
TIMEOUT=120
if [ -r "$ROOT/proc/cmdline" ]; then
  CMDLINE=$(cat "$ROOT/proc/cmdline")
  for word in $CMDLINE; do
    case "$word" in
      vmtest.boot=*) BOOT=${word#vmtest.boot=} ;;
      vmtest.release=*) RELEASE=${word#vmtest.release=} ;;
      vmtest.check_timeout=*) TIMEOUT=${word#vmtest.check_timeout=} ;;
    esac
  done
fi
case "$TIMEOUT" in
  '' | *[!0-9]*) TIMEOUT=120 ;;
esac
[ "$TIMEOUT" -gt 0 ] || TIMEOUT=120
# how long to wait for asynchronously appearing devices
WAIT=10
[ "$TIMEOUT" -ge "$WAIT" ] || WAIT=$TIMEOUT

TMP=$ROOT/tmp/vmtest.$$
mkdir -p "$TMP" "$ROOT/mnt"

DETAIL=

# --- helpers -----------------------------------------------------------------

# oneline: stdin to one printable line (first non-blank line, bounded).
oneline() {
  sed -n '/[^[:space:]]/{p;q;}' | tr -cd '[:print:]' | cut -c1-"$MAX_DETAIL"
}

# run_t CMD ARGS...: run an external command with the per-tool timeout, output
# captured in $TMP/out. Sets MSG to the first output line, "timed out ..." or
# the exit status. Returns the command's status (1 on timeout).
run_t() {
  rm -f "$TMP/timeout"
  "$@" >"$TMP/out" 2>&1 </dev/null &
  rt_pid=$!
  (
    rt_n=0
    while [ "$rt_n" -lt "$TIMEOUT" ] && kill -0 "$rt_pid" 2>/dev/null; do
      sleep 1
      rt_n=$((rt_n + 1))
    done
    if kill -0 "$rt_pid" 2>/dev/null; then
      : >"$TMP/timeout"
      kill -9 "$rt_pid" 2>/dev/null
    fi
  ) >/dev/null 2>&1 &
  rt_wd=$!
  wait "$rt_pid"
  rt_rc=$?
  kill "$rt_wd" 2>/dev/null
  wait "$rt_wd" 2>/dev/null
  MSG=$(oneline <"$TMP/out")
  if [ -e "$TMP/timeout" ]; then
    MSG="timed out after ${TIMEOUT}s"
    return 1
  fi
  [ -n "$MSG" ] || MSG="exit status $rt_rc"
  return "$rt_rc"
}

# step LABEL CMD ARGS...: run_t; on failure DETAIL becomes "LABEL: message".
step() {
  st_label=$1
  shift
  run_t "$@" && return 0
  DETAIL="$st_label: $MSG"
  return 1
}

# best CMD ARGS...: cleanup, result ignored.
best() {
  run_t "$@" || :
}

# try_mod MODULE...: load modules that may be built in or absent.
try_mod() {
  for tm_mod in "$@"; do
    best modprobe "$tm_mod"
  done
}

# wait_for TEST ARGS...: poll `test` up to WAIT seconds.
wait_for() {
  wf_n=0
  while ! test "$@"; do
    [ "$wf_n" -lt "$WAIT" ] || return 1
    sleep 1
    wf_n=$((wf_n + 1))
  done
}

# bound_to DRIVER: succeed when a USB interface is bound to DRIVER.
bound_to() {
  for bt_e in "$ROOT/sys/bus/usb/drivers/$1"/*:*; do
    if [ -e "$bt_e" ] || [ -L "$bt_e" ]; then
      return 0
    fi
  done
  return 1
}

# result FUNC NAME: run check function FUNC, print the verdict for NAME.
result() {
  DETAIL=
  if "$1"; then
    printf 'VMTEST PASS %s\n' "$2"
  else
    r_detail=$(printf '%s' "${DETAIL:-failed}" | oneline)
    printf 'VMTEST FAIL %s: %s\n' "$2" "${r_detail:-failed}"
  fi
}

write_key() {
  printf '%s' "$PASSPHRASE" >"$TMP/key"
}

# --- checks ------------------------------------------------------------------

chk_kernel_release() {
  if [ -z "$RELEASE" ]; then
    DETAIL="vmtest.release missing from the kernel command line"
    return 1
  fi
  kr_actual=$(oneline <"$ROOT/proc/sys/kernel/osrelease" 2>/dev/null)
  if [ "$kr_actual" != "$RELEASE" ]; then
    DETAIL="expected release $RELEASE, got ${kr_actual:-nothing}"
    return 1
  fi
}

# nvme_dev SERIAL FALLBACK: set NVME_DEV to /dev/<ctrl>n1 of the controller with
# that serial; without sys/class/nvme, to FALLBACK. Else set DETAIL, return 1.
nvme_dev() {
  if [ ! -d "$ROOT/sys/class/nvme" ]; then
    NVME_DEV="$ROOT/dev/$2"
    return 0
  fi
  for nd_c in "$ROOT"/sys/class/nvme/*; do
    [ -r "$nd_c/serial" ] || continue
    # the kernel pads serials with spaces
    nd_s=$(oneline <"$nd_c/serial" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    if [ "$nd_s" = "$1" ]; then
      NVME_DEV="$ROOT/dev/${nd_c##*/}n1"
      return 0
    fi
  done
  DETAIL="no NVMe disk with serial $1"
  return 1
}

luks_body() {
  try_mod nvme
  step "modprobe dm_crypt" modprobe dm_crypt || return 1
  nvme_dev vmtest-data nvme0n1 || return 1
  wait_for -e "$NVME_DEV" || { DETAIL="$NVME_DEV missing"; return 1; }
  write_key
  step "cryptsetup luksFormat" cryptsetup luksFormat --batch-mode --type luks2 \
    --pbkdf pbkdf2 --pbkdf-force-iterations 1000 --key-file "$TMP/key" \
    "$NVME_DEV" || return 1
  step "cryptsetup open" cryptsetup open --key-file "$TMP/key" \
    "$NVME_DEV" vmtest-data || return 1
  step "mkfs.ext4" mkfs.ext4 -q -F "$ROOT/dev/mapper/vmtest-data" || return 1
  mkdir -p "$ROOT/mnt/luks"
  step "mount ext4" mount -t ext4 "$ROOT/dev/mapper/vmtest-data" "$ROOT/mnt/luks" || return 1
  printf '%s\n' luks-data >"$ROOT/mnt/luks/probe" || { DETAIL="write to ext4 failed"; return 1; }
  [ "$(cat "$ROOT/mnt/luks/probe" 2>/dev/null)" = luks-data ] || { DETAIL="read-back from ext4 differs"; return 1; }
}

chk_luks_ext4_nvme() {
  luks_body
  lb_rc=$?
  best umount "$ROOT/mnt/luks"
  best cryptsetup close vmtest-data
  return "$lb_rc"
}

chk_lsm_no_btf() {
  ln_lsm=$(cat "$ROOT/sys/kernel/security/lsm" 2>/dev/null)
  if [ -z "$ln_lsm" ]; then
    DETAIL="cannot read sys/kernel/security/lsm"
    return 1
  fi
  for ln_bad in selinux apparmor smack tomoyo loadpin safesetid bpf; do
    case ",$ln_lsm," in
      *",$ln_bad,"*)
        DETAIL="unexpected LSM $ln_bad in $ln_lsm"
        return 1
        ;;
    esac
  done
  if [ -e "$ROOT/sys/kernel/btf/vmlinux" ]; then
    DETAIL="BTF is present (/sys/kernel/btf/vmlinux)"
    return 1
  fi
}

containers_body() {
  step "modprobe br_netfilter" modprobe br_netfilter || return 1
  try_mod overlay veth bridge nf_tables nft_chain_nat
  cb_d=$ROOT/mnt/overlay-test
  mkdir -p "$cb_d/lo" "$cb_d/up" "$cb_d/wk" "$cb_d/mg"
  step "overlay mount" mount -t overlay overlay \
    -o "lowerdir=$cb_d/lo,upperdir=$cb_d/up,workdir=$cb_d/wk" "$cb_d/mg" || return 1
  best umount "$cb_d/mg"
  step "unshare namespaces" unshare --net --pid --fork --mount --uts --ipc true || return 1
  step "bridge creation" ip link add vmbr0 type bridge || return 1
  step "veth creation" ip link add vm0 type veth peer name vm1 || return 1
  step "bridge attach" ip link set vm0 master vmbr0 || return 1
  step "nft table" nft add table inet vmtest || return 1
  step "nft chain" nft add chain inet vmtest in '{ type filter hook input priority 0; }' || return 1
}

chk_containers() {
  containers_body
  cb_rc=$?
  best ip link del vm0
  best ip link del vmbr0
  best nft delete table inet vmtest
  return "$cb_rc"
}

chk_nested_kvm() {
  try_mod kvm_amd kvm_intel
  if [ ! -e "$ROOT/dev/kvm" ]; then
    DETAIL="/dev/kvm is missing (nested KVM unavailable)"
    return 1
  fi
}

# fs_probe LABEL TYPE IMAGE MOUNTPOINT: loop mount, write, read back.
fs_probe() {
  mkdir -p "$4"
  step "mount $2" mount -t "$2" -o loop "$3" "$4" || return 1
  printf '%s\n' "$2-data" >"$4/probe" || { DETAIL="write to $2 failed"; return 1; }
  [ "$(cat "$4/probe" 2>/dev/null)" = "$2-data" ] || { DETAIL="read-back from $2 differs"; return 1; }
}

removable_body() {
  try_mod loop exfat vfat ntfs3 isofs
  rb_m=$ROOT/mnt/removable
  for rb_fs in exfat vfat ntfs3; do
    rb_img=$TMP/$rb_fs.img
    step "truncate $rb_fs image" truncate -s 64M "$rb_img" || return 1
    case "$rb_fs" in
      exfat) step "mkfs.exfat" mkfs.exfat "$rb_img" || return 1 ;;
      vfat) step "mkfs.vfat" mkfs.vfat "$rb_img" || return 1 ;;
      ntfs3) step "mkfs.ntfs" mkfs.ntfs -F -Q "$rb_img" || return 1 ;;
    esac
    fs_probe "$rb_fs" "$rb_fs" "$rb_img" "$rb_m/$rb_fs" || return 1
    best umount "$rb_m/$rb_fs"
  done
  # isofs: the source tree is also the mount point, so the mount must show the
  # image's own content.
  mkdir -p "$rb_m/iso"
  printf '%s\n' iso-data >"$rb_m/iso/probe"
  step "mkisofs" mkisofs -quiet -r -o "$TMP/iso.img" "$rb_m/iso" || return 1
  step "mount iso9660" mount -t iso9660 -o loop,ro "$TMP/iso.img" "$rb_m/iso" || return 1
  [ "$(cat "$rb_m/iso/probe" 2>/dev/null)" = iso-data ] || { DETAIL="read-back from iso9660 differs"; return 1; }
}

chk_removable_fs() {
  removable_body
  rb_rc=$?
  best umount "$ROOT/mnt/removable/iso"
  best umount "$ROOT/mnt/removable/exfat"
  best umount "$ROOT/mnt/removable/vfat"
  best umount "$ROOT/mnt/removable/ntfs3"
  return "$rb_rc"
}

chk_usb_storage() {
  try_mod xhci_pci usb_storage uas sd_mod
  for us_drv in uas usb-storage; do
    wait_for_bound "$us_drv" || { DETAIL="no USB interface bound to $us_drv"; return 1; }
  done
}

chk_usb_net() {
  try_mod xhci_pci usbnet cdc_ether
  wait_for_bound cdc_ether || { DETAIL="no USB interface bound to cdc_ether"; return 1; }
}

wait_for_bound() {
  wb_n=0
  while ! bound_to "$1"; do
    [ "$wb_n" -lt "$WAIT" ] || return 1
    sleep 1
    wb_n=$((wb_n + 1))
  done
}

# boot3_s2idle: select s2idle, arm the RTC alarm, freeze. The write returns once
# the guest woke up; the runner may wake it through the QEMU monitor.
boot3_s2idle() {
  si_f=$ROOT/sys/power/mem_sleep
  si_cur=$(tr -d '[]' <"$si_f" 2>/dev/null)
  case " $si_cur " in
    *" s2idle "*) ;;
    *)
      printf 'VMTEST FAIL s2idle-resume: s2idle is not offered in mem_sleep (%s)\n' "$(printf '%s' "$si_cur" | oneline)"
      return 0
      ;;
  esac
  if ! (printf '%s\n' s2idle >"$si_f") 2>"$TMP/err"; then
    printf 'VMTEST FAIL s2idle-resume: selecting s2idle failed: %s\n' "$(oneline <"$TMP/err")"
    return 0
  fi
  # no udev here: load the clock that wakes the guest and the wake button
  try_mod rtc_cmos button
  if ! step "rtcwake" rtcwake -u -m no -s 3; then
    printf 'VMTEST FAIL s2idle-resume: %s\n' "$(printf '%s' "$DETAIL" | oneline)"
    return 0
  fi
  printf 'VMTEST SUSPEND\n'
  # No timeout: the write returns only after the guest woke up.
  if (printf '%s\n' freeze >"$ROOT/sys/power/state") 2>"$TMP/err"; then
    printf 'VMTEST PASS s2idle-resume\n'
  else
    si_msg=$(oneline <"$TMP/err")
    printf 'VMTEST FAIL s2idle-resume: write to /sys/power/state failed: %s\n' "${si_msg:-error}"
  fi
}

# --- hibernation -------------------------------------------------------------

# open_swap: open the LUKS swap on the second NVMe disk as vmtest-swap.
open_swap() {
  try_mod nvme
  step "modprobe dm_crypt" modprobe dm_crypt || return 1
  nvme_dev vmtest-swap nvme1n1 || return 1
  wait_for -e "$NVME_DEV" || { DETAIL="$NVME_DEV missing"; return 1; }
  write_key
}

prepare_swap() {
  open_swap || return 1
  step "cryptsetup luksFormat swap" cryptsetup luksFormat --batch-mode --type luks2 \
    --pbkdf pbkdf2 --pbkdf-force-iterations 1000 --key-file "$TMP/key" \
    "$NVME_DEV" || return 1
  step "cryptsetup open swap" cryptsetup open --key-file "$TMP/key" \
    "$NVME_DEV" vmtest-swap || return 1
  step "mkswap" mkswap "$ROOT/dev/mapper/vmtest-swap" || return 1
  step "swapon" swapon "$ROOT/dev/mapper/vmtest-swap" || return 1
}

# swap_devno: print maj:min of the vmtest-swap mapping.
swap_devno() {
  for sd_d in "$ROOT"/sys/block/dm-*; do
    if [ "$(cat "$sd_d/dm/name" 2>/dev/null)" = vmtest-swap ] && [ -r "$sd_d/dev" ]; then
      oneline <"$sd_d/dev"
      return 0
    fi
  done
  for sd_f in "$ROOT/sys/class/block/dm-0/dev" "$ROOT/sys/block/dm-0/dev"; do
    if [ -r "$sd_f" ]; then
      oneline <"$sd_f"
      return 0
    fi
  done
  return 1
}

# usb_disk DRIVER: succeed when a block device exists below an interface bound
# to DRIVER.
usb_disk() {
  for ud_d in "$ROOT/sys/bus/usb/drivers/$1"/*:*/host*/target*/*/block/*; do
    if [ -e "$ud_d" ]; then
      return 0
    fi
  done
  return 1
}

# wait_usb_disks: wait up to TIMEOUT seconds for the uas and usb-storage disks.
# On failure DETAIL names the drivers whose disk is missing.
wait_usb_disks() {
  wu_n=0
  while :; do
    wu_miss=
    for wu_drv in uas usb-storage; do
      usb_disk "$wu_drv" || wu_miss="${wu_miss:+$wu_miss and }$wu_drv"
    done
    [ -z "$wu_miss" ] && return 0
    if [ "$wu_n" -ge "$TIMEOUT" ]; then
      DETAIL="no block device below an interface bound to $wu_miss"
      return 1
    fi
    sleep 1
    wu_n=$((wu_n + 1))
  done
}

boot1_hibernate() {
  if ! wait_usb_disks; then
    printf 'VMTEST FAIL hibernate-resume: %s\n' "$(printf '%s' "$DETAIL" | oneline)"
    return 0
  fi
  if ! prepare_swap; then
    printf 'VMTEST FAIL hibernate-resume: %s\n' "$(printf '%s' "$DETAIL" | oneline)"
    return 0
  fi
  printf 'VMTEST HIBERNATE\n'
  # No timeout: the write returns only after the image was resumed.
  if (printf '%s\n' disk >"$ROOT/sys/power/state") 2>"$TMP/err"; then
    printf 'VMTEST PASS hibernate-resume\n'
  else
    hb_msg=$(oneline <"$TMP/err")
    printf 'VMTEST FAIL hibernate-resume: write to /sys/power/state failed: %s\n' "${hb_msg:-error}"
  fi
}

boot2_resume() {
  if ! open_swap; then
    printf 'VMTEST FAIL hibernate-resume: %s\n' "$(printf '%s' "$DETAIL" | oneline)"
    return 0
  fi
  if ! step "cryptsetup open swap" cryptsetup open --key-file "$TMP/key" \
    "$NVME_DEV" vmtest-swap; then
    printf 'VMTEST FAIL hibernate-resume: %s\n' "$(printf '%s' "$DETAIL" | oneline)"
    return 0
  fi
  b2_dev=$(swap_devno)
  if [ -z "$b2_dev" ]; then
    printf 'VMTEST FAIL hibernate-resume: cannot find the vmtest-swap device number\n'
    return 0
  fi
  # A successful resume continues the boot 1 process, which reports the result.
  if ! (printf '%s\n' "$b2_dev" >"$ROOT/sys/power/resume") 2>"$TMP/err"; then
    printf 'VMTEST FAIL hibernate-resume: write to /sys/power/resume failed: %s\n' "$(oneline <"$TMP/err")"
    return 0
  fi
  printf 'VMTEST FAIL hibernate-resume: no hibernation image was resumed\n'
}

# --- main --------------------------------------------------------------------

if [ "$BOOT" = 3 ]; then
  boot3_s2idle
elif [ "$BOOT" = 2 ]; then
  boot2_resume
else
  result chk_kernel_release kernel-release
  result chk_luks_ext4_nvme luks-ext4-nvme
  result chk_lsm_no_btf lsm-no-btf
  result chk_containers containers
  result chk_nested_kvm nested-kvm
  result chk_removable_fs removable-fs
  result chk_usb_storage usb-storage
  result chk_usb_net usb-net
  boot1_hibernate
fi
printf 'VMTEST DONE\n'
rm -rf "$TMP"
