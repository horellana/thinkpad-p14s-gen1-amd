#!/usr/bin/env bats
# T75, T76: the real required-options.txt and keep-modules.list state the VM
# test drivers and the initrd modules (specs: kernel-config "VM test drivers
# as modules", kernel-package "Package-defined initrd modules").

setup() {
  load ../helpers/common
  common_setup
  LIST="$REPO_ROOT/channel/thinkpad-p14s-gen1-amd/packages/aux-files/required-options.txt"
  KEEP="$REPO_ROOT/keep-modules.list"
}

teardown() {
  common_teardown
}

# normalised_keep: module names of the keep list, comments dropped, hyphens
# turned into underscores.
normalised_keep() {
  sed -e 's/#.*//' -e 's/[[:space:]]//g' -e 's/-/_/g' "$KEEP" | command grep -v '^$'
}

@test "required-options.txt requires the VM test drivers as modules, not built in" {
  [ -f "$LIST" ]
  local opt missing=()
  for opt in VIRTIO_PCI VIRTIO_BLK VIRTIO_NET VIRTIO_CONSOLE NET_9P NET_9P_VIRTIO 9P_FS DRM_CIRRUS_QEMU; do
    command grep -qx "CONFIG_${opt}=m" "$LIST" || missing+=("CONFIG_${opt}=m")
  done
  if ((${#missing[@]})); then
    echo "required-options.txt lacks: ${missing[*]}" >&2
    return 1
  fi
}

@test "keep-modules.list protects the VM and laptop boot modules from regeneration" {
  [ -f "$KEEP" ]
  local mod missing=() names
  names=$(normalised_keep)
  for mod in virtio_pci virtio_blk virtio_net virtio_console 9pnet 9pnet_virtio 9p cirrus_qemu \
    nvme dm_crypt xhci_pci usbhid hid_generic; do
    printf '%s\n' "$names" | command grep -qx "$mod" || missing+=("$mod")
  done
  if ((${#missing[@]})); then
    echo "keep-modules.list lacks: ${missing[*]}" >&2
    return 1
  fi
}
