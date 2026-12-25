#!/usr/bin/env bash
# Level A kernel boot test: boot the built kernel under QEMU/KVM with the
# generated minimal initramfs and report one line per check on stdout.
#   run-level-a.sh [--kernel-out DIR] [--initramfs FILE] [--timeout S]
# Environment (CLI > environment > default):
#   VM_A_QEMU          QEMU binary (qemu-system-x86_64 from PATH)
#   VM_A_KERNEL_OUT    kernel output with bzImage and lib/modules/<release>
#                      (default: guix build of the package in the channel,
#                      with --cores=$KERNEL_BUILD_CORES or nproc)
#   VM_A_INITRAMFS     ready initramfs (skips make-initramfs.sh)
#   VM_A_TIMEOUT       seconds per boot (900)
#   VM_A_CHECK_TIMEOUT per-tool timeout inside the guest (120)
#   VM_A_ACCEL         kvm (default), or tcg to emulate the guest, with every
#                      CPU feature, on a machine without KVM
#   VM_A_KVM_DEVICE    KVM device (/dev/kvm), not needed with tcg
#   VM_A_WORKDIR       work directory, never removed (default: mktemp -d,
#                      removed after a successful run, kept after a failure)
#   VM_A_EXTRA_APPEND  extra kernel command line words
#   VM_A_MEMORY / VM_A_SMP  guest memory in MiB (2048) and CPUs (2)
#   VM_A_WAKE_DELAY    seconds after "VMTEST SUSPEND" (boot 3, s2idle) before
#                      the runner sends system_wakeup on the QEMU monitor, and
#                      again before it sends system_powerdown, when the guest
#                      has not reported a result by itself (10)
# Two serial ports per boot: ttyS0 is the kernel console (serial-bootN.log), ttyS1
# carries the guest's protocol lines (results-bootN.log); only the latter is
# parsed. The command line always has usb-storage.delay_use=0, before
# VM_A_EXTRA_APPEND.
# Three boots: 1 the checks and hibernation, 2 the resume, 3 s2idle. Every boot
# has a QEMU monitor on the fifos <workdir>/monitor.in and monitor.out.
# Result lines go to stdout, diagnostics to stderr. Exit 0 all checks passed,
# 1 a check failed, timed out or the guest crashed, 2 usage or precondition.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
# shellcheck source=scripts/lib/kernel-release.sh
. "$HERE/../lib/kernel-release.sh"
# shellcheck source=scripts/lib/build-cores.sh
. "$HERE/../lib/build-cores.sh"

CHECKS=(kernel-release luks-ext4-nvme lsm-no-btf containers nested-kvm
  removable-fs usb-storage usb-net s2idle-resume hibernate-resume)
GRACE=3
wake_delay=${VM_A_WAKE_DELAY:-10}

say() { echo "vm-a: $*" >&2; }

usage() {
  echo "usage: run-level-a.sh [--kernel-out DIR] [--initramfs FILE] [--timeout S]" >&2
  exit 2
}

precondition() {
  say "$*"
  exit 2
}

kernel_out=${VM_A_KERNEL_OUT:-}
initramfs=${VM_A_INITRAMFS:-}
timeout_s=${VM_A_TIMEOUT:-900}
while (($# > 0)); do
  case "$1" in
    --kernel-out) (($# >= 2)) || usage; kernel_out=$2; shift 2 ;;
    --initramfs) (($# >= 2)) || usage; initramfs=$2; shift 2 ;;
    --timeout) (($# >= 2)) || usage; timeout_s=$2; shift 2 ;;
    *) usage ;;
  esac
done
check_timeout=${VM_A_CHECK_TIMEOUT:-120}
for v in "$timeout_s" "$check_timeout" "${VM_A_MEMORY:-2048}" "${VM_A_SMP:-2}" "${VM_A_WAKE_DELAY:-10}"; do
  [[ "$v" =~ ^[1-9][0-9]*$ ]] || precondition "not a positive integer: $v"
done
qemu=${VM_A_QEMU:-qemu-system-x86_64}
kvm=${VM_A_KVM_DEVICE:-/dev/kvm}
accel=${VM_A_ACCEL:-kvm}
case "$accel" in
  kvm) accel_args=(-enable-kvm -cpu host) ;;
  tcg) accel_args=(-accel tcg -cpu max) ;;
  *) precondition "VM_A_ACCEL is not kvm or tcg: $accel" ;;
esac

workdir=''
own_workdir=0
qemu_pid=''
failed=0

# shellcheck disable=SC2317 # runs through the EXIT trap
cleanup() {
  if [[ -n "$qemu_pid" ]]; then stop_qemu "$qemu_pid"; fi
  if ((own_workdir)); then
    if ((failed)); then
      say "workdir kept: $workdir"
    else
      rm -rf "$workdir"
    fi
  fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# alive PID: running (not exited, not a zombie).
alive() {
  local state
  state=$(sed -n 's/^State:[[:space:]]*\(.\).*/\1/p' "/proc/$1/status" 2>/dev/null)
  [[ -n "$state" && "$state" != Z ]]
}

stop_qemu() {
  local pid=$1 n
  kill "$pid" 2>/dev/null
  for ((n = 0; n < GRACE * 5; n++)); do
    alive "$pid" || break
    sleep 0.2
  done
  alive "$pid" && kill -9 "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null
  qemu_pid=''
}

# Preconditions.
[[ "$accel" == tcg || (-r "$kvm" && -w "$kvm") ]] || precondition "KVM device $kvm is not readable and writable"
if [[ -z "$kernel_out" ]]; then
  export_build_cores || exit
  kernel_out=$(guix build -L "$REPO/channel" linux-thinkpad-p14s-gen1-amd | tail -n 1) ||
    precondition "guix build of linux-thinkpad-p14s-gen1-amd failed"
  [[ -n "$kernel_out" ]] || precondition "guix build printed no kernel output"
fi
release=$(kernel_release "$REPO/channel/thinkpad-p14s-gen1-amd/packages/linux.scm") ||
  precondition "cannot derive the kernel release from the channel's linux.scm"
[[ -f "$kernel_out/bzImage" ]] || precondition "$kernel_out has no bzImage"
[[ -d "$kernel_out/lib/modules/$release" ]] ||
  precondition "$kernel_out has no lib/modules/$release"

if [[ -n "${VM_A_WORKDIR:-}" ]]; then
  workdir=$VM_A_WORKDIR
  mkdir -p "$workdir" || precondition "cannot create workdir $workdir"
else
  workdir=$(mktemp -d "${TMPDIR:-/tmp}/vm-a.XXXXXX") || precondition "cannot create a workdir"
  own_workdir=1
fi

if [[ -z "$initramfs" ]]; then
  initramfs="$workdir/initramfs.img"
  "$HERE/make-initramfs.sh" --kernel-out "$kernel_out" --out "$initramfs" >&2 ||
    precondition "initramfs generation failed"
fi
[[ -f "$initramfs" ]] || precondition "initramfs $initramfs does not exist"

# Drives, created once and reused by every boot.
for img in nvme-data:256M nvme-swap:1536M usb-uas:64M usb-storage:64M; do
  truncate -s "${img#*:}" "$workdir/${img%%:*}.img" ||
    precondition "cannot create the drive images in $workdir"
done

# serial_lines N: results log of boot N without trailing CRs.
serial_lines() {
  sed 's/\r$//' "$workdir/results-boot$1.log" 2>/dev/null
}

# seen N MARKER: the serial log of boot N has the line "VMTEST MARKER".
seen() {
  serial_lines "$1" | command grep -aqx -- "VMTEST $2"
}

serial_tail() {
  echo "vm-a: last 50 console lines of boot $1:" >&2
  sed 's/\r$//' "$workdir/serial-boot$1.log" 2>/dev/null | tail -n 50 >&2
  echo "vm-a: results of boot $1:" >&2
  serial_lines "$1" >&2
}

# has_result N: the serial log of boot N has a PASS or FAIL result line.
has_result() {
  serial_lines "$1" | command grep -aqE '^VMTEST (PASS|FAIL) '
}

# monitor_send CMD: write one command line to the QEMU monitor of the boot.
# Opened read-write so that it never blocks.
monitor_send() {
  say "sending $1 on the QEMU monitor"
  printf '%s\n' "$1" 1<>"$workdir/monitor.in"
}

# run_boot N: boot the guest and wait for it to finish (DONE) or hibernate.
# After "VMTEST SUSPEND" without a result for $wake_delay seconds it sends
# system_wakeup on the monitor, and system_powerdown after another delay.
# Returns 0 when boot N ended in an orderly way, 1 after printing a failure.
run_boot() {
  local n=$1 args deadline=$((SECONDS + timeout_s)) status
  local suspended=0 stage=0 since=0 source
  : >"$workdir/serial-boot$n.log"
  : >"$workdir/results-boot$n.log"
  for source in in out; do
    [[ -p "$workdir/monitor.$source" ]] || mkfifo "$workdir/monitor.$source"
  done
  args=("${accel_args[@]}" -machine q35 -nodefaults -no-reboot -display none
    -m "${VM_A_MEMORY:-2048}" -smp "${VM_A_SMP:-2}" -rtc base=utc
    -monitor "pipe:$workdir/monitor"
    -kernel "$kernel_out/bzImage" -initrd "$initramfs"
    -append "console=ttyS0 panic=-1 vmtest.boot=$n vmtest.release=$release vmtest.check_timeout=$check_timeout usb-storage.delay_use=0${VM_A_EXTRA_APPEND:+ $VM_A_EXTRA_APPEND}"
    -serial "file:$workdir/serial-boot$n.log" -serial "file:$workdir/results-boot$n.log"
    -drive "if=none,id=nvmed,file=$workdir/nvme-data.img,format=raw" -device "nvme,drive=nvmed,serial=vmtest-data"
    -drive "if=none,id=nvmes,file=$workdir/nvme-swap.img,format=raw" -device "nvme,drive=nvmes,serial=vmtest-swap"
    -device "qemu-xhci,id=xhci"
    -drive "if=none,id=uasd,file=$workdir/usb-uas.img,format=raw"
    -device "usb-uas,id=uas0,bus=xhci.0" -device "scsi-hd,bus=uas0.0,drive=uasd"
    -drive "if=none,id=usbd,file=$workdir/usb-storage.img,format=raw"
    -device "usb-storage,bus=xhci.0,drive=usbd"
    -netdev "user,id=usbnet0" -device "usb-net,bus=xhci.0,netdev=usbnet0")
  "$qemu" "${args[@]}" </dev/null >"$workdir/qemu-boot$n.out" 2>&1 &
  qemu_pid=$!
  while alive "$qemu_pid"; do
    if ((SECONDS >= deadline)); then
      stop_qemu "$qemu_pid"
      say "timeout after ${timeout_s}s waiting for VM results (boot $n)"
      serial_tail "$n"
      return 1
    fi
    if ((stage < 2)) && seen "$n" SUSPEND && ! has_result "$n"; then
      if ((!suspended)); then suspended=1; since=$SECONDS; fi
      if ((SECONDS - since >= wake_delay)); then
        if ((stage == 0)); then monitor_send system_wakeup; else monitor_send system_powerdown; fi
        stage=$((stage + 1))
        since=$SECONDS
      fi
    fi
    sleep 0.2
  done
  wait "$qemu_pid"
  status=$?
  qemu_pid=''
  if ((suspended)); then
    case $stage in
      0) say "s2idle woke by itself (RTC alarm)" ;;
      1) say "s2idle wake source: system_wakeup" ;;
      *) say "s2idle wake source: system_powerdown" ;;
    esac
  fi
  if ! seen "$n" DONE && ! seen "$n" HIBERNATE; then
    say "QEMU exited with status $status before the guest finished (boot $n)"
    serial_tail "$n"
    tail -n 20 "$workdir/qemu-boot$n.out" >&2
    return 1
  fi
  return 0
}

# Results of boot 1 are kept as received even when it fails. A boot 2 that did
# not end in an orderly way proves nothing about the resume, so it is ignored.
# Boot 3 (s2idle) is independent of the hibernation result and always runs.
boots=1
run_boot 1 || failed=1
if ((!failed)) && ! seen 1 DONE && seen 1 HIBERNATE; then
  if run_boot 2; then boots=2; else failed=1; fi
fi
run_boot 3 || failed=1

# Collect the results of every boot.
declare -A state detail
unknown=()
for ((b = 1; b <= 3; b++)); do
  ((b == 2 && boots < 2)) && continue
  while IFS= read -r line; do
    [[ "$line" == "VMTEST "* ]] || continue
    body=${line#VMTEST }
    case "$body" in
      PASS\ *) verdict=PASS; rest=${body#PASS } ;;
      FAIL\ *) verdict=FAIL; rest=${body#FAIL } ;;
      *) continue ;;
    esac
    name=${rest%%:*}
    msg=''
    [[ "$rest" == *:* ]] && msg=${rest#*: }
    [[ "$name" =~ ^[a-z0-9-]+$ ]] || continue
    known=0
    for c in "${CHECKS[@]}"; do [[ "$c" == "$name" ]] && known=1; done
    if ((!known)); then
      [[ " ${unknown[*]:-} " == *" $name "* ]] || unknown+=("$name")
    elif [[ -n "${state[$name]:-}" ]]; then
      state[$name]=FAIL
      detail[$name]="duplicate result"
    else
      state[$name]=$verdict
      detail[$name]=$msg
    fi
  done < <(serial_lines "$b")
done

for c in "${CHECKS[@]}"; do
  case "${state[$c]:-}" in
    PASS) echo "PASS $c" ;;
    FAIL)
      failed=1
      echo "FAIL $c: ${detail[$c]:-no detail}"
      ;;
    *)
      failed=1
      echo "FAIL $c: no result"
      ;;
  esac
done
for c in "${unknown[@]}"; do
  failed=1
  echo "FAIL $c: unknown check"
done

exit "$failed"
