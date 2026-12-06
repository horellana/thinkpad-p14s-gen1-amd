#!/usr/bin/env bats
# shellcheck disable=SC2030,SC2031  # env set per test; bats runs each test in its own subshell
# Tests for the optional Docker check of scripts/smoke-check.sh (plan cases
# T158-T162 and T164, Amendment 3). Without SMOKE_DOCKER_IMAGE the fifth line is
# "SKIP docker: <reason>", no container starts and the exit code is unchanged.
# Same stubs and fixtures as smoke-check.bats.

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
  export SMOKE_STUB_UNAME_R="7.3.6-p14s-gen1-amd"
  export SMOKE_STUB_DMESG_FILE="$FX/dmesg-clean.log"
  export SMOKE_STUB_LSMOD_FILE="$FX/lsmod.txt"
  unset SMOKE_DOCKER_IMAGE SMOKE_STUB_SUDO_DENIED SMOKE_STUB_DOCKER_EXIT SMOKE_STUB_SUDO_HANG SMOKE_STUB_DOCKER_HANG
  export SMOKE_TIMEOUT=2
}

teardown() {
  common_teardown
}

run_smoke() {
  run --separate-stderr bash "$SCRIPT"
}

# expect_no_docker_call: the docker stub was never invoked.
expect_no_docker_call() {
  local n
  n=$(command grep -c '^docker' "$STUB_LOG" || true)
  [[ $n == 0 ]] || { echo "docker was called $n times"; return 1; }
}

# expect_skip_line: line 5 is a SKIP docker line with a non-empty reason.
expect_skip_line() {
  [[ ${#lines[@]} -eq 5 ]] || { echo "lines: ${#lines[@]}: $output"; return 1; }
  [[ ${lines[4]} == "SKIP docker: "?* ]] || { echo "line 5: ${lines[4]}"; return 1; }
}

# --- T158 --------------------------------------------------------------

@test "healthy system without SMOKE_DOCKER_IMAGE reports four PASS lines then a SKIP docker line and exits 0" {
  run_smoke
  [[ $status -eq 0 ]]
  [[ ${#lines[@]} -eq 5 ]]
  [[ ${lines[0]} == "PASS kernel-release" ]]
  [[ ${lines[1]} == "PASS firmware" ]]
  [[ ${lines[2]} == "PASS modules" ]]
  [[ ${lines[3]} == "PASS cpufreq" ]]
  expect_skip_line
}

# --- T159 --------------------------------------------------------------

@test "without SMOKE_DOCKER_IMAGE no container is started even when docker would fail" {
  export SMOKE_STUB_DOCKER_EXIT=1
  run_smoke
  [[ $status -eq 0 ]]
  expect_skip_line
  expect_no_docker_call
}

@test "without SMOKE_DOCKER_IMAGE a hanging docker is never waited for" {
  export SMOKE_STUB_DOCKER_HANG=1
  local start=$SECONDS
  run_smoke
  local elapsed=$((SECONDS - start))
  [[ $status -eq 0 ]]
  expect_skip_line
  expect_no_docker_call
  ((elapsed < 2)) || { echo "took ${elapsed}s"; return 1; }
}

# --- T160 --------------------------------------------------------------

@test "without SMOKE_DOCKER_IMAGE a wrong kernel release still fails the run and the SKIP line stays" {
  export SMOKE_STUB_UNAME_R="7.3.5-gnu"
  run_smoke
  [[ $status -ne 0 ]]
  [[ ${lines[0]} == "FAIL kernel-release: "*"7.3.5-gnu"* ]]
  expect_skip_line
}

@test "without SMOKE_DOCKER_IMAGE a firmware failure still fails the run and the SKIP line stays" {
  export SMOKE_STUB_DMESG_FILE="$FX/dmesg-amdgpu-fail.log"
  run_smoke
  [[ $status -ne 0 ]]
  [[ ${lines[1]} == "FAIL firmware: "*"amdgpu/renoir_dmcub.bin"* ]]
  expect_skip_line
}

# --- T161 --------------------------------------------------------------

@test "an empty SMOKE_DOCKER_IMAGE counts as unset: SKIP, no container, exit 0" {
  export SMOKE_DOCKER_IMAGE=""
  run_smoke
  [[ $status -eq 0 ]]
  [[ ${lines[3]} == "PASS cpufreq" ]]
  expect_skip_line
  expect_no_docker_call
}

# --- T162 --------------------------------------------------------------

@test "the SKIP reason names SMOKE_DOCKER_IMAGE so the user knows how to enable the check" {
  run_smoke
  [[ ${lines[4]} == "SKIP docker: "*SMOKE_DOCKER_IMAGE* ]]
}

# --- T164 --------------------------------------------------------------

@test "the versioned default allowlist does not tolerate a regulatory.db load failure" {
  unset SMOKE_FIRMWARE_ALLOWLIST
  printf '%s\n' '[    4.0] platform regulatory.0: Direct firmware load for regulatory.db failed with error -2' \
    >"$FX/dmesg-regdb.log"
  export SMOKE_STUB_DMESG_FILE="$FX/dmesg-regdb.log"
  run_smoke
  [[ $status -ne 0 ]]
  [[ ${lines[1]} == "FAIL firmware: "*"regulatory.db"* ]]
}
