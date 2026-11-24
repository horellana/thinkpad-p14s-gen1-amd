#!/usr/bin/env bats
# The real required-options.txt parses with the real checker and states the
# options the kernel-package and kernel-config specs promise.

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  common_setup
  AUX="$REPO_ROOT/channel/thinkpad-p14s-gen1-amd/packages/aux-files"
  LIST="$AUX/required-options.txt"
}

teardown() {
  common_teardown
}

# listed_value OPTION: print the value the list requires for CONFIG_<OPTION>.
listed_value() {
  command grep -E "^CONFIG_$1=" "$LIST" | tail -n1 | cut -d= -f2-
}

@test "required-options.txt is accepted by the checker as well-formed" {
  [ -f "$LIST" ]
  : >"$TEST_ROOT/.config"
  run --separate-stderr bash "$AUX/check-required-options.sh" "$LIST" "$TEST_ROOT/.config"
  # Every option is missing from the empty .config: exit 1, never 2 (format error).
  [ "$status" -eq 1 ]
}

@test "required-options.txt requires the boot, graphics, network and virtualization options as enabled" {
  [ -f "$LIST" ]
  local opt value
  for opt in DM_CRYPT EXT4_FS BLK_DEV_NVME DRM_AMDGPU IWLWIFI R8169 USB_RTL8152 \
    THINKPAD_ACPI KVM_AMD OVERLAY_FS BRIDGE_NETFILTER BT USB_VIDEO_CLASS; do
    value=$(listed_value "$opt")
    if [[ "$value" != y && "$value" != m ]]; then
      echo "CONFIG_$opt must be required as y or m, list says: '${value:-<absent>}'" >&2
      return 1
    fi
  done
}

@test "required-options.txt requires acpi-cpufreq and hibernation built in" {
  [ -f "$LIST" ]
  [ "$(listed_value X86_ACPI_CPUFREQ)" = y ]
  [ "$(listed_value HIBERNATION)" = y ]
}

@test "required-options.txt requires exactly landlock and yama as active LSMs" {
  [ -f "$LIST" ]
  [ "$(listed_value LSM)" = '"landlock,yama"' ]
}

@test "required-options.txt requires debug info, foreign drivers, IPMI and amd-pstate to be off" {
  [ -f "$LIST" ]
  local opt
  for opt in DEBUG_INFO DEBUG_INFO_BTF DRM_I915 DRM_XE DRM_NOUVEAU IPMI_HANDLER X86_AMD_PSTATE; do
    if [[ "$(listed_value "$opt")" != n ]]; then
      echo "CONFIG_$opt must be required as n, list says: '$(listed_value "$opt")'" >&2
      return 1
    fi
  done
}
