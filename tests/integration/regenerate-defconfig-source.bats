#!/usr/bin/env bats
# T53: scripts/regenerate-defconfig.sh with the real kernel source, the real
# localmodconfig and Guix's base config. Needs KERNEL_SOURCE_TARBALL and a
# kernel build toolchain (manifest-kernel.scm). Never compiles the kernel.

# HOME of the invoking user, captured before common_setup replaces it.
REAL_HOME=$HOME
DEFCONFIG_REL=channel/thinkpad-p14s-gen1-amd/packages/aux-files/p14s-gen1-amd.defconfig

setup() {
  load ../helpers/common
  common_setup
}

teardown() {
  common_teardown
}

# bats test_tags=slow
@test "regeneration keeps a keep-list module, drops unlisted filesystems and applies the trim fragment" {
  require_kernel_source
  guix_linux_scm=$(readlink -f "$REAL_HOME/.config/guix/current/share/guile/site/3.0/gnu/packages/linux.scm" 2>/dev/null || true)
  base=$(ls "$(dirname "$guix_linux_scm")"/aux-files/linux-libre/*-x86_64.conf 2>/dev/null | sort -V | tail -n1)
  [[ -n "$base" && -f "$base" ]] || skip "no Guix <series>-x86_64.conf found"
  # Premise of the test: the base builds these filesystems as modules.
  command grep -qx 'CONFIG_EXFAT_FS=m' "$base"
  command grep -qx 'CONFIG_JFS_FS=m' "$base"
  command grep -qx 'CONFIG_NILFS2_FS=m' "$base"
  # ... and builds these drivers in, which no list of loaded modules can show.
  command grep -qx 'CONFIG_RAPIDIO=y' "$base"
  command grep -qx 'CONFIG_FDDI=y' "$base"
  command grep -qx 'CONFIG_XEN_BLKDEV_FRONTEND=y' "$base"

  fixtures="$REPO_ROOT/tests/fixtures/regenerate"
  src="$TEST_ROOT/linux-src"
  mkdir -p "$src"
  tar -xf "$KERNEL_SOURCE_TARBALL" -C "$src" --strip-components=1

  repo="$TEST_ROOT/repo"
  copy_repo_tree "$repo" scripts/regenerate-defconfig.sh scripts/modules-by-default.sh \
    builtin-options.list
  mkdir -p "$repo/$(dirname "$DEFCONFIG_REL")"
  cp "$fixtures/keep-small.list" "$repo/keep-modules.list"
  cp "$fixtures/trim-small.config" "$repo/trim.config"
  echo '# placeholder' >"$repo/$DEFCONFIG_REL"
  [[ -f "$repo/scripts/regenerate-defconfig.sh" ]]

  run bash "$repo/scripts/regenerate-defconfig.sh" \
    --modules "$fixtures/modprobed-small.db" --source "$src" --base "$base"
  echo "$output" | tail -n 20
  [[ "$status" -eq 0 ]]

  out="$repo/$DEFCONFIG_REL"
  command grep -qx 'CONFIG_EXFAT_FS=m' "$out"
  ! command grep -q '^CONFIG_JFS_FS=' "$out"
  ! command grep -q '^CONFIG_NILFS2_FS=' "$out"
  ! command grep -q '^CONFIG_DRM_I915=' "$out"
  command grep -qx 'CONFIG_LSM="landlock,yama"' "$out"

  # CM-T15: unused built-in drivers are gone from the expanded configuration.
  cp "$out" "$src/.config"
  make -C "$src" olddefconfig >"$TEST_ROOT/make.log" 2>&1
  local opt left=()
  for opt in RAPIDIO FDDI XEN_BLKDEV_FRONTEND; do
    if command grep -Eq "^CONFIG_$opt=[ym]\$" "$src/.config"; then left+=("$opt"); fi
  done
  echo "still enabled: ${left[*]}"
  [[ ${#left[@]} -eq 0 ]]
}
