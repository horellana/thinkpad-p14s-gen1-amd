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
  [ "$(cfg "$TEST_ROOT/out" X86_ACPI_CPUFREQ)" = m ]
}

# names_of VALUE CONFIG: option names of CONFIG, without CONFIG_, set to VALUE.
names_of() {
  sed -n "s/^CONFIG_\([A-Za-z0-9_]*\)=$1\$/\1/p" "$2" | sort
}

# The configuration is converted in the out-of-tree directory, whose generated
# Makefile runs the source tree's targets, so the source tree stays clean.
# bats test_tags=slow
@test "CM-T13 the committed defconfig builds in only the listed options and those that cannot be modules" {
  require_kernel_source
  configure "$TEST_ROOT/out"
  cp "$TEST_ROOT/out/.config" "$TEST_ROOT/committed.config"

  run bash "$REPO_ROOT/scripts/modules-by-default.sh" "$TEST_ROOT/out"
  echo "$output" | tail -n 20
  local converted=$status

  local list="$REPO_ROOT/builtin-options.list"
  [ -f "$list" ]
  names_of y "$TEST_ROOT/committed.config" >"$TEST_ROOT/builtin"
  names_of m "$TEST_ROOT/out/.config" >"$TEST_ROOT/modules"
  local can_be_modules missing
  can_be_modules=$(comm -12 "$TEST_ROOT/builtin" "$TEST_ROOT/modules")
  missing=$(comm -23 <(sed -e 's/#.*//' "$list" | awk 'NF { print $1 }' | sort) "$TEST_ROOT/builtin")
  if [[ -n "$can_be_modules" ]]; then
    echo "built in but can be a module: ${can_be_modules//$'\n'/ }"
  fi
  if [[ -n "$missing" ]]; then
    echo "listed but not built in: ${missing//$'\n'/ }"
  fi
  if ! cmp -s "$TEST_ROOT/committed.config" "$TEST_ROOT/out/.config"; then
    echo "all differences (< committed, > after modules-by-default.sh):"
    diff "$TEST_ROOT/committed.config" "$TEST_ROOT/out/.config" | command grep '^[<>]' || true
  fi
  [ "$converted" -eq 0 ]
  [ -z "$can_be_modules" ]
  [ -z "$missing" ]
  cmp "$TEST_ROOT/committed.config" "$TEST_ROOT/out/.config"
}

# Sub-options that exist only while their parent is built in.
# bats test_tags=slow
@test "CM-T14 expanded defconfig keeps the ACPI I2C region, the serial console and the battery and thermal sensors" {
  require_kernel_source
  configure "$TEST_ROOT/out"
  local opt
  for opt in ACPI_I2C_OPREGION SERIAL_8250_CONSOLE POWER_SUPPLY_HWMON THERMAL_HWMON; do
    echo "CONFIG_$opt=$(cfg "$TEST_ROOT/out" "$opt")"
    [ "$(cfg "$TEST_ROOT/out" "$opt")" = y ]
  done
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
