#!/usr/bin/env bats
# shellcheck disable=SC2030,SC2031  # env set per test; bats runs each test in its own subshell
# Tests for scripts/smoke-check.sh (plan cases T55-T66). Every external command
# (uname, sudo, lsmod, docker) is a stub from tests/stubs/smoke; sysfs,
# modules.builtin and the firmware allowlist come from per-test copies of
# tests/fixtures/smoke.

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  common_setup
  use_stubs
  export PATH="$REPO_ROOT/tests/stubs/smoke:$PATH"

  SCRIPT="$REPO_ROOT/scripts/smoke-check.sh"
  FX="$TEST_ROOT/smoke"
  cp -a "$REPO_ROOT/tests/fixtures/smoke" "$FX"

  export SMOKE_SYSFS="$FX/sysfs"
  export SMOKE_MODULES_BUILTIN="$FX/modules.builtin"
  export SMOKE_FIRMWARE_ALLOWLIST="$FX/firmware-allowlist.txt"
  export SMOKE_DOCKER_IMAGE="smoke-test:local"
  export SMOKE_STUB_UNAME_R="7.3.6-p14s-gen1-amd"
  export SMOKE_STUB_DMESG_FILE="$FX/dmesg-clean.log"
  export SMOKE_STUB_LSMOD_FILE="$FX/lsmod.txt"
  unset SMOKE_STUB_SUDO_DENIED SMOKE_STUB_DOCKER_EXIT SMOKE_STUB_SUDO_HANG SMOKE_STUB_DOCKER_HANG
  export SMOKE_TIMEOUT=2
}

teardown() {
  common_teardown
}

# run_smoke: run the script; stdout in $output/$lines, stderr in $stderr.
run_smoke() {
  run --separate-stderr bash "$SCRIPT"
}

# expect_report_shape: exactly five lines, one per check, in the fixed order.
expect_report_shape() {
  [[ ${#lines[@]} -eq 5 ]]
  [[ ${lines[0]} == "PASS kernel-release" || ${lines[0]} == "FAIL kernel-release: "* ]]
  [[ ${lines[1]} == "PASS firmware" || ${lines[1]} == "FAIL firmware: "* ]]
  [[ ${lines[2]} == "PASS modules" || ${lines[2]} == "FAIL modules: "* ]]
  [[ ${lines[3]} == "PASS cpufreq" || ${lines[3]} == "FAIL cpufreq: "* ]]
  [[ ${lines[4]} == "PASS docker" || ${lines[4]} == "FAIL docker: "* ]]
}

# without_module NAME: drop NAME from the lsmod fixture used by the stub.
without_module() {
  command grep -v "^$1 " "$FX/lsmod.txt" >"$FX/lsmod.new"
  mv "$FX/lsmod.new" "$FX/lsmod.txt"
}

# --- T55 ---------------------------------------------------------------

@test "healthy system reports five PASS lines in order and exits 0" {
  run_smoke
  [[ $status -eq 0 ]]
  [[ ${#lines[@]} -eq 5 ]]
  [[ ${lines[0]} == "PASS kernel-release" ]]
  [[ ${lines[1]} == "PASS firmware" ]]
  [[ ${lines[2]} == "PASS modules" ]]
  [[ ${lines[3]} == "PASS cpufreq" ]]
  [[ ${lines[4]} == "PASS docker" ]]
}

@test "kernel log is read only through non-interactive 'sudo -n dmesg'" {
  run_smoke
  [[ $status -eq 0 ]]
  command grep -q '^sudo' "$STUB_LOG"
  run command grep -v -x -e 'sudo -n dmesg' <(command grep '^sudo' "$STUB_LOG")
  [[ $status -eq 1 ]]
}

# --- T56 / T57 ---------------------------------------------------------

@test "a different kernel release fails the first check, names it, and the rest still run" {
  export SMOKE_STUB_UNAME_R="7.3.5-gnu"
  run_smoke
  [[ $status -ne 0 ]]
  expect_report_shape
  [[ ${lines[0]} == "FAIL kernel-release: "*"7.3.5-gnu"* ]]
  [[ ${lines[1]} == "PASS firmware" ]]
  [[ ${lines[2]} == "PASS modules" ]]
  [[ ${lines[3]} == "PASS cpufreq" ]]
  [[ ${lines[4]} == "PASS docker" ]]
}

@test "kernel release must end in -p14s-gen1-amd, not merely contain it" {
  export SMOKE_STUB_UNAME_R="7.3.6-p14s-gen1-amd-x"
  run_smoke
  [[ $status -ne 0 ]]
  expect_report_shape
  [[ ${lines[0]} == "FAIL kernel-release: "*"7.3.6-p14s-gen1-amd-x"* ]]
}

# --- T58 / T59 / T60 ---------------------------------------------------

@test "a firmware load failure in the kernel log fails the firmware check and names the file" {
  export SMOKE_STUB_DMESG_FILE="$FX/dmesg-amdgpu-fail.log"
  run_smoke
  [[ $status -ne 0 ]]
  expect_report_shape
  [[ ${lines[0]} == "PASS kernel-release" ]]
  [[ ${lines[1]} == "FAIL firmware: "*"amdgpu/renoir_dmcub.bin"* ]]
  [[ ${lines[2]} == "PASS modules" ]]
}

@test "firmware lines that are not load failures do not fail the firmware check" {
  export SMOKE_STUB_DMESG_FILE="$FX/dmesg-harmless.log"
  run_smoke
  [[ $status -eq 0 ]]
  [[ ${lines[1]} == "PASS firmware" ]]
}

@test "an iwlwifi newer-API failure matching the allowlist passes" {
  export SMOKE_STUB_DMESG_FILE="$FX/dmesg-iwlwifi-fallback.log"
  run_smoke
  [[ $status -eq 0 ]]
  [[ ${lines[1]} == "PASS firmware" ]]
}

@test "a non-allowlisted failure next to a tolerated one still fails and is named" {
  cat "$FX/dmesg-iwlwifi-fallback.log" "$FX/dmesg-amdgpu-fail.log" >"$FX/dmesg-mixed.log"
  export SMOKE_STUB_DMESG_FILE="$FX/dmesg-mixed.log"
  run_smoke
  [[ $status -ne 0 ]]
  [[ ${lines[1]} == "FAIL firmware: "*"amdgpu/renoir_dmcub.bin"* ]]
}

@test "tolerance comes from the allowlist file: an allowlist that does not match the line does not tolerate it" {
  printf 'something-unrelated .*never matches\n' >"$FX/other-allowlist.txt"
  export SMOKE_FIRMWARE_ALLOWLIST="$FX/other-allowlist.txt"
  export SMOKE_STUB_DMESG_FILE="$FX/dmesg-iwlwifi-fallback.log"
  run_smoke
  [[ $status -ne 0 ]]
  [[ ${lines[1]} == "FAIL firmware: "* ]]
}

@test "the versioned default allowlist exists and tolerates the iwlwifi newer-API pattern" {
  [[ -s "$REPO_ROOT/scripts/firmware-allowlist.txt" ]]
  unset SMOKE_FIRMWARE_ALLOWLIST
  printf '%s\n' \
    '[    4.812345] iwlwifi 0000:03:00.0: Direct firmware load for iwlwifi-cc-a0-77.ucode failed with error -2' \
    >"$FX/dmesg-default-allowlist.log"
  export SMOKE_STUB_DMESG_FILE="$FX/dmesg-default-allowlist.log"
  run_smoke
  [[ $status -eq 0 ]]
  [[ ${lines[1]} == "PASS firmware" ]]
}

# --- T61 / T62 ---------------------------------------------------------

@test "each required module missing from lsmod and from modules.builtin fails the modules check naming it" {
  local mod
  for mod in amdgpu iwlwifi r8169 btusb thinkpad_acpi uvcvideo; do
    cp "$REPO_ROOT/tests/fixtures/smoke/lsmod.txt" "$FX/lsmod.txt"
    without_module "$mod"
    run_smoke
    [[ $status -ne 0 ]] || { echo "no failure for missing $mod"; return 1; }
    expect_report_shape
    [[ ${lines[2]} == "FAIL modules: "*"$mod"* ]] || { echo "modules line for $mod: ${lines[2]}"; return 1; }
    [[ ${lines[0]} == "PASS kernel-release" ]]
    [[ ${lines[3]} == "PASS cpufreq" ]]
  done
}

@test "a required module that is only built in counts as present" {
  local mod
  for mod in amdgpu iwlwifi r8169 btusb thinkpad_acpi uvcvideo; do
    cp "$REPO_ROOT/tests/fixtures/smoke/lsmod.txt" "$FX/lsmod.txt"
    cp "$REPO_ROOT/tests/fixtures/smoke/modules.builtin" "$FX/modules.builtin"
    without_module "$mod"
    printf 'kernel/drivers/misc/%s.ko\n' "$mod" >>"$FX/modules.builtin"
    run_smoke
    [[ $status -eq 0 ]] || { echo "built-in $mod not accepted: $output"; return 1; }
    [[ ${lines[2]} == "PASS modules" ]]
  done
}

@test "a module whose name merely starts with a required one does not satisfy it" {
  without_module btusb
  printf 'btusb_foo               16384  0\n' >>"$FX/lsmod.txt"
  run_smoke
  [[ $status -ne 0 ]]
  [[ ${lines[2]} == "FAIL modules: "*"btusb"* ]]
}

# --- T63 ---------------------------------------------------------------

@test "cpufreq driver acpi-cpufreq passes" {
  run_smoke
  [[ ${lines[3]} == "PASS cpufreq" ]]
}

@test "cpufreq driver amd-pstate fails because this model has no ACPI CPPC" {
  echo amd-pstate >"$FX/sysfs/devices/system/cpu/cpu0/cpufreq/scaling_driver"
  run_smoke
  [[ $status -ne 0 ]]
  expect_report_shape
  [[ ${lines[3]} == "FAIL cpufreq: "* ]]
}

@test "cpufreq driver amd-pstate-epp and any other driver fail" {
  local drv
  for drv in amd-pstate-epp intel_pstate; do
    echo "$drv" >"$FX/sysfs/devices/system/cpu/cpu0/cpufreq/scaling_driver"
    run_smoke
    [[ $status -ne 0 ]]
    [[ ${lines[3]} == "FAIL cpufreq: "* ]] || { echo "$drv: ${lines[3]}"; return 1; }
  done
}

@test "missing scaling_driver file fails the cpufreq check" {
  rm "$FX/sysfs/devices/system/cpu/cpu0/cpufreq/scaling_driver"
  run_smoke
  [[ $status -ne 0 ]]
  expect_report_shape
  [[ ${lines[3]} == "FAIL cpufreq: "* ]]
}

# --- T64 ---------------------------------------------------------------

@test "docker runs the chosen image offline with --rm --network none and never pulls" {
  run_smoke
  [[ $status -eq 0 ]]
  [[ ${lines[4]} == "PASS docker" ]]
  local line words=() i image_at=-1 rm_at=-1 net_at=-1 pull_at=-1 run_at=-1
  line=$(command grep '^docker run ' "$STUB_LOG")
  read -r -a words <<<"$line"
  for i in "${!words[@]}"; do
    case "${words[i]}" in
      run) run_at=$i ;;
      --rm) rm_at=$i ;;
      --pull=never) pull_at=$i ;;
      --network) [[ ${words[i + 1]:-} == none ]] && net_at=$i ;;
      smoke-test:local) image_at=$i ;;
    esac
  done
  ((run_at > 0 && rm_at > run_at && net_at > run_at && pull_at > run_at)) || { echo "options missing: $line"; return 1; }
  ((image_at > rm_at && image_at > net_at + 1 && image_at > pull_at)) || { echo "image not after options: $line"; return 1; }
  run command grep -Ec '^docker pull( |$)' "$STUB_LOG"
  [[ $output == 0 ]]
}

@test "docker failure fails the docker check and the exit status" {
  export SMOKE_STUB_DOCKER_EXIT=1
  run_smoke
  [[ $status -ne 0 ]]
  expect_report_shape
  [[ ${lines[0]} == "PASS kernel-release" ]]
  [[ ${lines[4]} == "FAIL docker: "* ]]
}

@test "unset SMOKE_DOCKER_IMAGE fails the docker check with a reason and starts no container" {
  unset SMOKE_DOCKER_IMAGE
  run_smoke
  [[ $status -ne 0 ]]
  expect_report_shape
  [[ ${lines[4]} == "FAIL docker: "?* ]]
  run command grep -c '^docker' "$STUB_LOG"
  [[ $output == 0 ]]
}

# --- T65 ---------------------------------------------------------------

@test "unreadable kernel log fails the firmware check with a reason, never passing on an empty log" {
  export SMOKE_STUB_SUDO_DENIED=1
  : >"$FX/dmesg-empty.log"
  export SMOKE_STUB_DMESG_FILE="$FX/dmesg-empty.log"
  run_smoke
  [[ $status -ne 0 ]]
  expect_report_shape
  [[ ${lines[1]} == "FAIL firmware: "?* ]]
  [[ ${lines[0]} == "PASS kernel-release" ]]
  [[ ${lines[2]} == "PASS modules" ]]
}

# --- T66 ---------------------------------------------------------------

@test "after a failed first check every remaining check still runs and reports" {
  export SMOKE_STUB_UNAME_R="7.2.12-gnu"
  export SMOKE_STUB_DMESG_FILE="$FX/dmesg-amdgpu-fail.log"
  without_module uvcvideo
  echo amd-pstate >"$FX/sysfs/devices/system/cpu/cpu0/cpufreq/scaling_driver"
  export SMOKE_STUB_DOCKER_EXIT=1
  run_smoke
  [[ $status -ne 0 ]]
  [[ ${#lines[@]} -eq 5 ]]
  [[ ${lines[0]} == "FAIL kernel-release: "* ]]
  [[ ${lines[1]} == "FAIL firmware: "* ]]
  [[ ${lines[2]} == "FAIL modules: "*"uvcvideo"* ]]
  [[ ${lines[3]} == "FAIL cpufreq: "* ]]
  [[ ${lines[4]} == "FAIL docker: "* ]]
}

# --- reviewer findings: non-interactive sudo ---------------------------

@test "a sudo password prompt is refused and reported as the firmware failure reason" {
  export SMOKE_STUB_SUDO_DENIED=1
  run_smoke
  [[ $status -ne 0 ]]
  expect_report_shape
  [[ ${lines[1]} == "FAIL firmware: "*"password is required"* ]]
  [[ ${lines[0]} == "PASS kernel-release" ]]
  [[ ${lines[2]} == "PASS modules" ]]
  [[ ${lines[3]} == "PASS cpufreq" ]]
  [[ ${lines[4]} == "PASS docker" ]]
}

# --- reviewer findings: timeouts ---------------------------------------

@test "a hanging 'sudo -n dmesg' is killed after SMOKE_TIMEOUT and fails the firmware check" {
  export SMOKE_STUB_SUDO_HANG=1
  local start=$SECONDS
  run_smoke
  local elapsed=$((SECONDS - start))
  [[ $status -ne 0 ]]
  expect_report_shape
  [[ ${lines[1]} == "FAIL firmware: "*"timed out"* ]]
  [[ ${lines[4]} == "PASS docker" ]]
  ((elapsed < 2 + 8)) || { echo "took ${elapsed}s"; return 1; }
}

@test "a hanging 'docker run' is killed after SMOKE_TIMEOUT and fails the docker check" {
  export SMOKE_STUB_DOCKER_HANG=1
  local start=$SECONDS
  run_smoke
  local elapsed=$((SECONDS - start))
  [[ $status -ne 0 ]]
  expect_report_shape
  [[ ${lines[4]} == "FAIL docker: "*"timed out"* ]]
  [[ ${lines[1]} == "PASS firmware" ]]
  ((elapsed < 2 + 8)) || { echo "took ${elapsed}s"; return 1; }
}

# --- reviewer findings: detector precision -----------------------------

@test "'firmware: failed to load <file>' fails the firmware check and names the file" {
  printf '%s\n' '[    3.1] amdgpu 0000:05:00.0: firmware: failed to load amdgpu/renoir_ta.bin (-2)' \
    >"$FX/dmesg-failed-to-load.log"
  export SMOKE_STUB_DMESG_FILE="$FX/dmesg-failed-to-load.log"
  run_smoke
  [[ $status -ne 0 ]]
  [[ ${lines[1]} == "FAIL firmware: "*"amdgpu/renoir_ta.bin"* ]]
}

@test "a firmware-bug message that merely says failed is not a firmware load failure" {
  printf '%s\n' \
    '[    0.812] ACPI BIOS Error (bug): [Firmware Bug]: BIOS _OSI method call failed' \
    '[    0.900] [Firmware Bug]: TSC ADJUST: CPU1: failed to sync' \
    >"$FX/dmesg-fwbug.log"
  export SMOKE_STUB_DMESG_FILE="$FX/dmesg-fwbug.log"
  run_smoke
  [[ $status -eq 0 ]]
  [[ ${lines[1]} == "PASS firmware" ]]
}

@test "regulatory.db load failure fails the firmware check unless the allowlist tolerates it" {
  printf '%s\n' '[    4.0] platform regulatory.0: Direct firmware load for regulatory.db failed with error -2' \
    >"$FX/dmesg-regdb.log"
  export SMOKE_STUB_DMESG_FILE="$FX/dmesg-regdb.log"
  run_smoke
  [[ $status -ne 0 ]]
  [[ ${lines[1]} == "FAIL firmware: "*"regulatory.db"* ]]

  printf 'regulatory\\.0: Direct firmware load for regulatory\\.db failed\n' >"$FX/regdb-allowlist.txt"
  export SMOKE_FIRMWARE_ALLOWLIST="$FX/regdb-allowlist.txt"
  run_smoke
  [[ $status -eq 0 ]]
  [[ ${lines[1]} == "PASS firmware" ]]
}
