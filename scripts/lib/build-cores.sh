# shellcheck shell=bash
# Sourced helper: export_build_cores adds --cores=<n> to GUIX_BUILD_OPTIONS
# (n = $KERNEL_BUILD_CORES if set, else nproc), keeping existing words. Returns
# 2 with a message on stderr when KERNEL_BUILD_CORES is not a positive integer.
export_build_cores() {
  local n=${KERNEL_BUILD_CORES-}
  if [[ -z "${KERNEL_BUILD_CORES+x}" ]]; then
    n=$(nproc)
  elif [[ ! "$n" =~ ^[1-9][0-9]*$ ]]; then
    echo "error: KERNEL_BUILD_CORES is not a positive integer: $n" >&2
    return 2
  fi
  export GUIX_BUILD_OPTIONS="${GUIX_BUILD_OPTIONS:+$GUIX_BUILD_OPTIONS }--cores=$n"
}
