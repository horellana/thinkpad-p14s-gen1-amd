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
#   VM_A_KVM_DEVICE    KVM device (/dev/kvm)
#   VM_A_WORKDIR       work directory, never removed (default: mktemp -d,
#                      removed after a successful run, kept after a failure)
#   VM_A_EXTRA_APPEND  extra kernel command line words
#   VM_A_MEMORY / VM_A_SMP  guest memory in MiB (2048) and CPUs (2)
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
for v in "$timeout_s" "$check_timeout" "${VM_A_MEMORY:-2048}" "${VM_A_SMP:-2}"; do
  [[ "$v" =~ ^[1-9][0-9]*$ ]] || precondition "not a positive integer: $v"
done
qemu=${VM_A_QEMU:-qemu-system-x86_64}
kvm=${VM_A_KVM_DEVICE:-/dev/kvm}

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
[[ -r "$kvm" && -w "$kvm" ]] || precondition "KVM device $kvm is not readable and writable"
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

# Drives, created once and reused by both boots.
for img in nvme-data:256M nvme-swap:1536M usb-uas:64M usb-storage:64M; do
  truncate -s "${img#*:}" "$workdir/${img%%:*}.img" ||
    precondition "cannot create the drive images in $workdir"
done

# serial_lines N: serial log of boot N without trailing CRs.
serial_lines() {
  sed 's/\r$//' "$workdir/serial-boot$1.log" 2>/dev/null
}

# seen N MARKER: the serial log of boot N has the line "VMTEST MARKER".
seen() {
  serial_lines "$1" | command grep -aqx -- "VMTEST $2"
}

serial_tail() {
  echo "vm-a: last 50 serial lines of boot $1:" >&2
  serial_lines "$1" | tail -n 50 >&2
}

# run_boot N: boot the guest and wait for it to finish (DONE) or hibernate.
# Returns 0 when boot N ended in an orderly way, 1 after printing a failure.
run_boot() {
  local n=$1 args deadline=$((SECONDS + timeout_s)) status
  : >"$workdir/serial-boot$n.log"
  args=(-enable-kvm -cpu host -machine q35 -nodefaults -no-reboot -display none
    -m "${VM_A_MEMORY:-2048}" -smp "${VM_A_SMP:-2}" -rtc base=utc
    -kernel "$kernel_out/bzImage" -initrd "$initramfs"
    -append "console=ttyS0 panic=-1 vmtest.boot=$n vmtest.release=$release vmtest.check_timeout=$check_timeout${VM_A_EXTRA_APPEND:+ $VM_A_EXTRA_APPEND}"
    -serial "file:$workdir/serial-boot$n.log"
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
    sleep 0.2
  done
  wait "$qemu_pid"
  status=$?
  qemu_pid=''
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
boots=1
run_boot 1 || failed=1
if ((!failed)) && ! seen 1 DONE && seen 1 HIBERNATE; then
  if run_boot 2; then boots=2; else failed=1; fi
fi

# Collect the results of every boot.
declare -A state detail
unknown=()
for ((b = 1; b <= boots; b++)); do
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
