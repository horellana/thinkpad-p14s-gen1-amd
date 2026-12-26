#!/usr/bin/env bats
# T68: the real regenerate-defconfig.sh with the real keep list and trim
# fragment, on the real kernel source and Guix's base config, then the real
# checker against the real required-options.txt. Needs KERNEL_SOURCE_TARBALL
# and the kernel toolchain (manifest-kernel.scm). Never compiles the kernel.

# HOME of the invoking user, captured before common_setup replaces it.
REAL_HOME=$HOME
AUX_REL=channel/thinkpad-p14s-gen1-amd/packages/aux-files

setup() {
  load ../helpers/common
  common_setup
}

teardown() {
  common_teardown
}

# bats test_tags=slow
@test "the regenerated real defconfig, expanded by olddefconfig, satisfies every required option" {
  require_kernel_source
  guix_linux_scm=$(readlink -f "$REAL_HOME/.config/guix/current/share/guile/site/3.0/gnu/packages/linux.scm" 2>/dev/null || true)
  base=$(ls "$(dirname "$guix_linux_scm")"/aux-files/linux-libre/*-x86_64.conf 2>/dev/null | sort -V | tail -n1)
  [[ -n "$base" && -f "$base" ]] || skip "no Guix <series>-x86_64.conf found"

  src="$TEST_ROOT/linux-src"
  mkdir -p "$src"
  tar -xf "$KERNEL_SOURCE_TARBALL" -C "$src" --strip-components=1

  repo="$TEST_ROOT/repo"
  copy_repo_tree "$repo"
  [[ -f "$repo/keep-modules.list" && -f "$repo/trim.config" ]]

  run bash "$repo/scripts/regenerate-defconfig.sh" \
    --modules "$REPO_ROOT/tests/fixtures/sj/modprobed-lsmod.db" --source "$src" --base "$base"
  echo "$output" | tail -n 20
  [[ "$status" -eq 0 ]]

  cp "$repo/$AUX_REL/p14s-gen1-amd.defconfig" "$src/.config"
  run make -C "$src" olddefconfig
  [[ "$status" -eq 0 ]]

  run bash "$repo/$AUX_REL/check-required-options.sh" "$repo/$AUX_REL/required-options.txt" "$src/.config"
  echo "$output"
  [[ "$status" -eq 0 ]]

  # CM-T16: what was regenerated is already modules by default.
  cp "$src/.config" "$TEST_ROOT/regenerated.config"
  run bash "$repo/scripts/modules-by-default.sh" "$src"
  echo "$output" | tail -n 20
  [[ "$status" -eq 0 ]]
  diff "$TEST_ROOT/regenerated.config" "$src/.config"
}
