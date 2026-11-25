#!/usr/bin/env bats
# Level A VM test (T157): the result port. The guest's protocol lines travel on
# ttyS1 (results-boot<N>.log), the kernel console on ttyS0 (serial-boot<N>.log).
# Run with
#   VM_KERNEL_OUT=<kernel output> guix shell -m manifest.scm -- \
#     bats -r tests/vm --filter-tags vm,level-a
# Skipped (or failed with VM_TESTS_REQUIRED=1) when the kernel or KVM is missing.
# T156 is the existing "the real kernel passes all ten level A checks" in
# level-a.bats.

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  common_setup
  require_vm
  RUNNER="$REPO_ROOT/scripts/vm/run-level-a.sh"
}

teardown() {
  common_teardown
}

# bats test_tags=vm,level-a
@test "the results files of a real run hold protocol lines only and the console file holds kernel messages" {
  export VM_A_WORKDIR="$TEST_ROOT/wd"
  run --separate-stderr "$RUNNER" --kernel-out "$VM_KERNEL_OUT"
  echo "$output"
  echo "$stderr" >&2
  [[ "$status" -eq 0 ]]
  local n line count
  for n in 1 2 3; do
    [[ -s "$VM_A_WORKDIR/results-boot$n.log" ]] || { echo "results-boot$n.log is missing or empty"; false; }
    count=0
    while IFS= read -r line; do
      line=${line%$'\r'}
      [[ -n "$line" ]] || continue
      [[ "$line" == "VMTEST "* ]] || { echo "results-boot$n.log: not a protocol line: [$line]"; false; }
      count=$((count + 1))
    done <"$VM_A_WORKDIR/results-boot$n.log"
    [[ "$count" -gt 0 ]]
  done
  command grep -aqE '^\[ *[0-9]+\.[0-9]+\] ' "$VM_A_WORKDIR/serial-boot1.log"
}
