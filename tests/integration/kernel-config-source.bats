#!/usr/bin/env bats
# The channel's defconfig and required-options list against the real kernel
# source. Slow: needs KERNEL_SOURCE_TARBALL (a local linux-X.Y.Z.tar.xz) and the
# kernel tools of manifest-kernel.scm. Only `make <name>_defconfig` runs, the
# kernel is never compiled and nothing is downloaded.

setup_file() {
  load ../helpers/common
  if [[ -n "${KERNEL_SOURCE_TARBALL:-}" && -f "$KERNEL_SOURCE_TARBALL" ]]; then
    export KSRC="$BATS_FILE_TMPDIR/linux"
    mkdir -p "$KSRC"
    tar -C "$KSRC" --strip-components=1 -xf "$KERNEL_SOURCE_TARBALL"
  fi
}

setup() {
  load ../helpers/common
  common_setup
  AUX="$REPO_ROOT/channel/thinkpad-p14s-gen1-amd/packages/aux-files"
  PKG=linux-thinkpad-p14s-gen1-amd
}

teardown() {
  common_teardown
}

# configure OUTDIR: install the channel defconfig as p14s_defconfig in the
# pristine source tree and expand it into OUTDIR/.config (out-of-tree, so the
# source tree stays clean between runs).
configure() {
  install -m 644 "$AUX/p14s-gen1-amd.defconfig" "$KSRC/arch/x86/configs/p14s_defconfig"
  mkdir -p "$1"
  make -C "$KSRC" O="$1" p14s_defconfig >"$1/make.log" 2>&1
}

# cfg OUTDIR NAME: value of CONFIG_NAME in OUTDIR/.config, or "unset".
cfg() {
  local line
  line=$(command grep -E "^CONFIG_$2=" "$1/.config" | head -n1) || true
  if [[ -z "$line" ]]; then echo unset; else echo "${line#*=}"; fi
}

# bats test_tags=slow
@test "expanded defconfig has no debug info, only landlock and yama LSMs, and hibernation" {
  require_kernel_source
  configure "$TEST_ROOT/out"
  [ "$(cfg "$TEST_ROOT/out" DEBUG_INFO)" != y ]
  [ "$(cfg "$TEST_ROOT/out" DEBUG_INFO_BTF)" != y ]
  [ "$(cfg "$TEST_ROOT/out" LSM)" = '"landlock,yama"' ]
  [ "$(cfg "$TEST_ROOT/out" HIBERNATION)" = y ]
}

# bats test_tags=slow
@test "expanded defconfig leaves out foreign GPU drivers, IPMI and amd-pstate and keeps acpi-cpufreq" {
  require_kernel_source
  configure "$TEST_ROOT/out"
  local opt
  for opt in DRM_I915 DRM_XE DRM_NOUVEAU IPMI_HANDLER X86_AMD_PSTATE; do
    [ "$(cfg "$TEST_ROOT/out" "$opt")" = unset ]
  done
  [ "$(cfg "$TEST_ROOT/out" X86_ACPI_CPUFREQ)" = y ]
}

# bats test_tags=slow
@test "expanded defconfig satisfies the required-options checker" {
  require_kernel_source
  configure "$TEST_ROOT/out"
  run --separate-stderr bash "$AUX/check-required-options.sh" "$AUX/required-options.txt" "$TEST_ROOT/out/.config"
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
}

# bats test_tags=slow
@test "expanding the defconfig twice from clean trees gives an identical .config" {
  require_kernel_source
  configure "$TEST_ROOT/out1"
  configure "$TEST_ROOT/out2"
  [ -s "$TEST_ROOT/out1/.config" ]
  cmp "$TEST_ROOT/out1/.config" "$TEST_ROOT/out2/.config"
}

# bats test_tags=slow
@test "the package derivation is stable across evaluations and independent of the checkout path" {
  run guix build -L "$REPO_ROOT/channel" -d "$PKG"
  [ "$status" -eq 0 ]
  drv1=${lines[-1]}
  [[ "$drv1" == /gnu/store/*.drv ]]
  run guix build -L "$REPO_ROOT/channel" -d "$PKG"
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = "$drv1" ]
  copy_repo_tree "$TEST_ROOT/elsewhere" .guix-channel channel
  run guix build -L "$TEST_ROOT/elsewhere/channel" -d "$PKG"
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = "$drv1" ]
  # No input refers to a path of the working checkout or of the copy.
  if command grep -qF "$REPO_ROOT" "$drv1"; then return 1; fi
  if command grep -qF "$TEST_ROOT" "$drv1"; then return 1; fi
}

# bats test_tags=slow
@test "a defconfig missing a required option fails the build before compiling and names the option" {
  require_kernel_source
  command grep -q '^CONFIG_R8169=' "$AUX/p14s-gen1-amd.defconfig"
  copy_repo_tree "$TEST_ROOT/broken" .guix-channel channel
  local bad="$TEST_ROOT/broken/channel/thinkpad-p14s-gen1-amd/packages/aux-files/p14s-gen1-amd.defconfig"
  sed -i '/^CONFIG_R8169=/d' "$bad"
  if command grep -q '^CONFIG_R8169=' "$bad"; then return 1; fi
  run guix build -L "$TEST_ROOT/broken/channel" "$PKG"
  [ "$status" -ne 0 ]
  [[ "$output" == *"missing required option: CONFIG_R8169"* ]]
  # The kernel was never compiled: no compiler lines in the build log tail.
  if printf '%s\n' "$output" | command grep -qE '^[[:space:]]+(CC|LD|AR|HOSTCC)[[:space:]]'; then return 1; fi
}
