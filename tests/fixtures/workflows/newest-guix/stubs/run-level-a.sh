#!/usr/bin/env bash
# scripts/vm/run-level-a.sh [--kernel-out DIR] [--timeout S]: records the boot
# and ends as SIM_BOOT says. No KVM here, and QEMU only in the manifest's
# environment.
set -euo pipefail
# shellcheck source=tests/fixtures/workflows/sim/stubs/lib.bash
. "$(dirname "${BASH_SOURCE[0]}")/../sim-stub-lib.bash"
kernel_out=${VM_A_KERNEL_OUT:-}
while (($# > 0)); do
  case "$1" in
    --kernel-out) kernel_out=$2; shift 2 ;;
    --timeout) shift 2 ;;
    *) refuse "usage: $1" ;;
  esac
done
record boot "${VM_A_ACCEL:-kvm} $kernel_out"
[[ -n "${SIM_MANIFEST_SHELL:-}" ]] || refuse "no QEMU: not in guix shell -m manifest.scm"
[[ "${VM_A_ACCEL:-kvm}" == tcg ]] || refuse "KVM device /dev/kvm is not readable and writable"
[[ -z "${VM_A_INITRAMFS:-}${VM_A_QEMU:-}" ]] || refuse "not the real boot"
command grep -qxF "$kernel_out" "$SIM_JOBDIR/built" || refuse "not built here: $kernel_out"
exit "$SIM_BOOT"
