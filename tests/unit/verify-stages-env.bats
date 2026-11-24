#!/usr/bin/env bats
# How the real stages call `guix shell`: only the unit stage may use --pure.
# The integration, slow and VM stages need the system guix and qemu, which a
# pure shell hides. Variables reach bats by plain environment inheritance.

bats_require_minimum_version 1.5.0

setup_file() {
  load ../helpers/common
  load ../fixtures/verify/lib
  vf_make_keys
}

teardown_file() {
  load ../helpers/common
  load ../fixtures/verify/lib
  vf_kill_agents
}

setup() {
  load ../helpers/common
  load ../fixtures/verify/lib
  common_setup
  vf_setup_stages_env
  unset VERIFY_KERNEL_OUT KERNEL_SOURCE_TARBALL
  vf_make_repo 7.3.6
}

teardown() {
  common_teardown
}

# shell_line: the logged `guix shell` call (exactly one expected).
shell_line() {
  [[ "$(command grep -c '^guix shell' "$STUB_LOG")" -eq 1 ]]
  command grep '^guix shell' "$STUB_LOG"
}

@test "T130b the unit stage runs bats through guix shell with the manifest" {
  vf_stage unit
  [[ "$status" -eq 0 ]]
  [[ "$(shell_line)" == *" -m manifest.scm"* ]]
  command grep -qE '^bats .*-r tests/unit' "$STUB_LOG"
}

@test "T130b the integration stage does not use a pure guix shell" {
  vf_stage integration
  [[ "$status" -eq 0 ]]
  local l
  l=$(shell_line)
  [[ "$l" == *" -m manifest.scm"* ]]
  [[ "$l" != *"--pure"* && "$l" != *" -C"* ]]
  command grep -qE '^bats .*-r tests/integration .*--filter-tags !slow' "$STUB_LOG"
}

@test "T130b the slow stage does not use a pure guix shell" {
  export KERNEL_SOURCE_TARBALL=/preset/linux-7.3.6.tar.xz
  vf_stage slow
  [[ "$status" -eq 0 ]]
  local l
  l=$(shell_line)
  [[ "$l" == *" -m manifest.scm"* ]]
  [[ "$l" != *"--pure"* ]]
  command grep -qE '^bats .*-r tests/integration .*--filter-tags slow' "$STUB_LOG"
}

@test "T130b the vm-a stage does not use a pure guix shell" {
  export VERIFY_KERNEL_OUT=/gnu/store/55555555555555555555555555555555-linux-p14s
  vf_stage vm-a
  [[ "$status" -eq 0 ]]
  local l
  l=$(shell_line)
  [[ "$l" == *" -m manifest.scm"* ]]
  [[ "$l" != *"--pure"* ]]
  command grep -qE '^bats .*-r tests/vm .*--filter-tags vm,level-a' "$STUB_LOG"
}

@test "T130b the vm-b stage does not use a pure guix shell" {
  export VERIFY_KERNEL_OUT=/gnu/store/66666666666666666666666666666666-linux-p14s
  vf_stage vm-b
  [[ "$status" -eq 0 ]]
  local l
  l=$(shell_line)
  [[ "$l" == *" -m manifest.scm"* ]]
  [[ "$l" != *"--pure"* ]]
  command grep -qE '^bats .*-r tests/vm .*--filter-tags vm,level-b' "$STUB_LOG"
}

@test "T130b the slow stage hands KERNEL_SOURCE_TARBALL to bats by inheritance" {
  export KERNEL_SOURCE_TARBALL=/preset/linux-7.3.6.tar.xz
  vf_stage slow
  [[ "$status" -eq 0 ]]
  [[ "$(shell_line)" != *"--pure"* ]]
  command grep -qx 'bats-env KERNEL_SOURCE_TARBALL=/preset/linux-7.3.6.tar.xz VM_TESTS_REQUIRED=UNSET VM_KERNEL_OUT=UNSET' "$STUB_LOG"
}

@test "T130b the vm stages hand VM_TESTS_REQUIRED and VM_KERNEL_OUT to bats by inheritance" {
  local s
  for s in vm-a vm-b; do
    : >"$STUB_LOG"
    export VERIFY_KERNEL_OUT=/gnu/store/77777777777777777777777777777777-linux-$s
    vf_stage "$s"
    [[ "$status" -eq 0 ]]
    [[ "$(shell_line)" != *"--pure"* ]]
    command grep -qx "bats-env KERNEL_SOURCE_TARBALL=UNSET VM_TESTS_REQUIRED=1 VM_KERNEL_OUT=/gnu/store/77777777777777777777777777777777-linux-$s" "$STUB_LOG"
  done
}
