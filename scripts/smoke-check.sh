#!/usr/bin/env bash
# Post-boot smoke check for the p14s-gen1-amd kernel.
# Prints exactly five lines (kernel-release, firmware, modules, cpufreq,
# docker), each "PASS <check>" or "FAIL <check>: <detail>"; the docker line is
# "SKIP docker: <reason>" when SMOKE_DOCKER_IMAGE is unset or empty. Every check
# always runs; the exit status is 0 only if none fails (SKIP is not a failure).
#
# Environment:
#   SMOKE_DOCKER_IMAGE        image to run offline, never pulled (optional; the
#                             docker check is skipped when unset or empty)
#   SMOKE_SYSFS               sysfs root (default /sys)
#   SMOKE_MODULES_BUILTIN     modules.builtin of the booted system
#   SMOKE_FIRMWARE_ALLOWLIST  ERE list of tolerated firmware log lines
#   SMOKE_TIMEOUT             seconds before sudo dmesg / docker run are killed (60)
set -uo pipefail

expected_suffix=-p14s-gen1-amd
expected_cpufreq_driver=acpi-cpufreq
required_modules=(amdgpu iwlwifi r8169 btusb thinkpad_acpi uvcvideo)

script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
sysfs=${SMOKE_SYSFS:-/sys}
allowlist=${SMOKE_FIRMWARE_ALLOWLIST:-$script_dir/firmware-allowlist.txt}

timeout_s=${SMOKE_TIMEOUT:-60}
failed=0

# report CHECK [DETAIL]: print PASS without a detail, FAIL with one.
report() {
  if (($# < 2)); then
    printf 'PASS %s\n' "$1"
  else
    printf 'FAIL %s: %s\n' "$1" "$2"
    failed=1
  fi
}

check_kernel_release() {
  local release
  if ! release=$(uname -r) || [[ -z $release ]]; then
    report kernel-release "cannot determine kernel release"
  elif [[ $release == *"$expected_suffix" ]]; then
    report kernel-release
  else
    report kernel-release "running $release, expected a release ending in $expected_suffix"
  fi
}

timed_out_detail() {
  printf 'timed out after %ss' "$timeout_s"
}

check_firmware() {
  local log rc patterns bad files
  log=$(timeout "$timeout_s" sudo -n dmesg 2>&1)
  rc=$?
  if ((rc == 124)); then
    report firmware "kernel log read $(timed_out_detail)"
    return
  elif ((rc != 0)); then
    report firmware "cannot read kernel log: ${log//$'\n'/ }"
    return
  elif [[ -z $log ]]; then
    report firmware "kernel log unreadable or empty"
    return
  fi
  if [[ ! -r $allowlist ]]; then
    report firmware "allowlist $allowlist unreadable"
    return
  fi
  # Drop comments and blank lines: an empty pattern would match every line.
  patterns=$(command grep -Ev '^[[:space:]]*(#|$)' "$allowlist")
  # Only real load failures count; other "firmware ... fail" lines (for
  # example ACPI [Firmware Bug] messages) are not failures.
  bad=$(printf '%s\n' "$log" |
    command grep -E 'Direct firmware load for [^[:space:]]+ failed|firmware: failed to load [^[:space:]]+' || true)
  if [[ -n $patterns && -n $bad ]]; then
    bad=$(printf '%s\n' "$bad" | command grep -Ev -e "$patterns" || true)
  fi
  if [[ -z $bad ]]; then
    report firmware
  else
    files=$(printf '%s\n' "$bad" |
      command sed -E 's/.*(Direct firmware load for|firmware: failed to load) ([^[:space:]]+).*/\2/' |
      paste -sd ' ' -)
    report firmware "firmware load failures ($files): $(printf '%s\n' "$bad" | paste -sd '|' -)"
  fi
}

check_modules() {
  local mod loaded missing=()
  local builtin=${SMOKE_MODULES_BUILTIN:-/run/booted-system/kernel/lib/modules/$(uname -r)/modules.builtin}
  loaded=$(lsmod 2>/dev/null | awk 'NR > 1 { print $1 }')
  for mod in "${required_modules[@]}"; do
    if printf '%s\n' "$loaded" | command grep -Fxq -e "$mod"; then
      continue
    fi
    if [[ -r $builtin ]] && command grep -Eq -e "/$mod\.ko\$" "$builtin"; then
      continue
    fi
    missing+=("$mod")
  done
  if ((${#missing[@]} == 0)); then
    report modules
  else
    report modules "missing (not loaded, not built in): ${missing[*]}"
  fi
}

check_cpufreq() {
  local file=$sysfs/devices/system/cpu/cpu0/cpufreq/scaling_driver driver
  if [[ ! -r $file ]] || ! driver=$(<"$file"); then
    report cpufreq "cannot read $file"
  elif [[ $driver == "$expected_cpufreq_driver" ]]; then
    report cpufreq
  else
    report cpufreq "driver is '$driver', expected $expected_cpufreq_driver"
  fi
}

check_docker() {
  local out rc
  if [[ -z ${SMOKE_DOCKER_IMAGE:-} ]]; then
    printf 'SKIP docker: SMOKE_DOCKER_IMAGE is not set\n'
    return
  fi
  out=$(timeout "$timeout_s" docker run --rm --network none --pull=never "$SMOKE_DOCKER_IMAGE" true 2>&1)
  rc=$?
  if ((rc == 0)); then
    report docker
  elif ((rc == 124)); then
    report docker "container from $SMOKE_DOCKER_IMAGE $(timed_out_detail)"
  else
    report docker "container from $SMOKE_DOCKER_IMAGE failed: ${out//$'\n'/ }"
  fi
}

check_kernel_release
check_firmware
check_modules
check_cpufreq
check_docker
exit "$failed"
