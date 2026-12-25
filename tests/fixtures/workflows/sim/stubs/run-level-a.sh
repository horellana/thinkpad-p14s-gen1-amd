#!/usr/bin/env bash
# scripts/vm/run-level-a.sh [--kernel-out DIR] [--initramfs FILE] [--timeout S]:
# the level A boot, ending as SIM_BOOT says. There is no KVM here, and QEMU is
# only in the manifest's environment.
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
need_guix
[[ -n "${SIM_MANIFEST_SHELL:-}" ]] || refuse "no QEMU: not in guix shell -m manifest.scm"
[[ "${VM_A_ACCEL:-kvm}" == tcg ]] || refuse "KVM device /dev/kvm is not readable and writable"
[[ -z "${VM_A_INITRAMFS:-}${VM_A_QEMU:-}" ]] || refuse "not the real boot"
[[ -e "$SIM_JOBDIR/built" ]] || refuse "the kernel is not built"
[[ "$kernel_out" == "$(store_path)" ]] || refuse "not the kernel of this build: '$kernel_out'"
exit "$SIM_BOOT"
