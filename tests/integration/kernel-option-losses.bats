#!/usr/bin/env bats
# scripts/compare-kernel-options.sh and the committed list of accepted losses on
# the real configurations of the packaged series and of the next one.  Slow:
# needs KERNEL_SOURCE_TARBALL (the packaged linux-X.Y.Z.tar.xz),
# KERNEL_NEXT_SOURCE_TARBALL (the next series) and the kernel tools of
# manifest-kernel.scm.  Only olddefconfig runs, as in update-linux.sh; the
# kernel is never compiled and nothing is downloaded.

# stderr is set by run --separate-stderr.
# shellcheck disable=SC2154

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  common_setup
  AUX="$REPO_ROOT/channel/thinkpad-p14s-gen1-amd/packages/aux-files"
}

teardown() {
  common_teardown
}

require_next_kernel_source() {
  if [[ -z "${KERNEL_NEXT_SOURCE_TARBALL:-}" ]]; then
    skip "KERNEL_NEXT_SOURCE_TARBALL is not set (path to the next series' linux-X.Y.tar.xz); slow test skipped"
  fi
  if [[ ! -f "$KERNEL_NEXT_SOURCE_TARBALL" ]]; then
    skip "KERNEL_NEXT_SOURCE_TARBALL=$KERNEL_NEXT_SOURCE_TARBALL is not a file; slow test skipped"
  fi
}

unpack() { # TARBALL DIR
  mkdir -p "$2"
  tar -C "$2" --strip-components=1 -xf "$1"
}

# expand TREE CONFIG: what CONFIG becomes in TREE, left in TREE/.config.  Kconfig
# uses the same toolchain as the build: LLVM once the manifest provides clang.
expand() {
  local llvm=()
  if command grep -q '"clang' "$REPO_ROOT/manifest-kernel.scm"; then
    llvm=(LLVM=1)
  fi
  cp "$2" "$1/.config"
  make -C "$1" "${llvm[@]}" olddefconfig >"$TEST_ROOT/make.log" 2>&1 || {
    cat "$TEST_ROOT/make.log"
    return 1
  }
}

# compare ACCEPTED_FILE
compare() {
  run --separate-stderr "$REPO_ROOT/scripts/compare-kernel-options.sh" \
    "$TEST_ROOT/old/.config" "$TEST_ROOT/new/.config" "$1" "$AUX/p14s-gen1-amd.defconfig"
  echo "status=$status"
  echo "$output"
  echo "$stderr"
}

# bats test_tags=slow
@test "CI-T360 the next real series loses only the accepted options among those the defconfig sets" {
  require_kernel_source
  require_next_kernel_source
  unpack "$KERNEL_SOURCE_TARBALL" "$TEST_ROOT/old"
  unpack "$KERNEL_NEXT_SOURCE_TARBALL" "$TEST_ROOT/new"
  expand "$TEST_ROOT/old" "$AUX/p14s-gen1-amd.defconfig"
  expand "$TEST_ROOT/new" "$TEST_ROOT/old/.config"
  # update-linux.sh converts the new series' configuration the same way
  bash "$REPO_ROOT/scripts/modules-by-default.sh" "$TEST_ROOT/new" >"$TEST_ROOT/make.log" 2>&1 || {
    cat "$TEST_ROOT/make.log"
    return 1
  }

  local list="$REPO_ROOT/ci/accepted-lost-options.txt" name
  compare "$list"
  printf '# %s\n' "${lines[@]}" >&3
  # every unaccepted loss of a defconfig option is printed here: a new one is a
  # decision for the maintainer, not something to add to the list in passing
  local lost
  lost=$(sed -n 's/^lost //p' <<<"$output")
  echo "lost: $lost"
  [[ -z "$lost" ]]
  [[ "$status" -eq 0 ]]
  for name in ANDROID_BINDER_IPC ANDROID_BINDERFS VME_BUS; do
    command grep -Eqx "accepted CONFIG_$name (gone|off)" <<<"$output"
  done
  # options that nobody sets are printed too
  command grep -Eq '^other CONFIG_[A-Za-z0-9_]+ (gone|off)$' <<<"$output"

  # without any one of the three the same configurations stop the series
  for name in ANDROID_BINDER_IPC ANDROID_BINDERFS VME_BUS; do
    command grep -vx "CONFIG_$name" "$list" >"$TEST_ROOT/shorter.txt"
    compare "$TEST_ROOT/shorter.txt"
    [[ "$status" -eq 3 ]]
    command grep -Eqx "lost CONFIG_$name (gone|off)" <<<"$output"
  done
}
