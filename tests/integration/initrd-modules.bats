#!/usr/bin/env bats
# T79 (fast part) and T137: the package declares its own initrd module list
# through the 'base-initrd-modules package property (read by Guix's
# base-initrd-modules), and an operating-system without initrd-modules that
# uses this kernel evaluates. Needs the guix daemon; never compiles the kernel.

setup() {
  load ../helpers/common
  common_setup
  CHANNEL="$REPO_ROOT/channel"
  FIX="$REPO_ROOT/tests/fixtures/vm-drivers"
}

teardown() {
  common_teardown
}

# initrd_modules: print the package's initrd modules, hyphens as underscores.
# guix repl's stderr (e.g. Guile's "newer than compiled" notes when the channel
# is also pulled) goes to a file so it does not leak into $output.
initrd_modules() {
  set -o pipefail
  guix repl -L "$CHANNEL" "$FIX/print-initrd-modules.scm" 2>"$BATS_TEST_TMPDIR/repl.err" |
    sed -n 's/^module: //p' | tr - _
}

@test "the package's initrd modules cover the laptop boot path and the Guix test VM" {
  run initrd_modules
  [ "$status" -eq 0 ]
  local mod missing=()
  for mod in nvme dm_crypt xhci_pci usbhid hid_generic \
    virtio_pci virtio_blk virtio_net virtio_console 9pnet_virtio 9p cirrus_qemu; do
    printf '%s\n' "$output" | command grep -qx "$mod" || missing+=("$mod")
  done
  if ((${#missing[@]})); then
    echo "initrd modules lack: ${missing[*]}" >&2
    echo "got: $(printf '%s ' $output)" >&2
    return 1
  fi
}

@test "the package's initrd modules do not inherit linux-libre's foreign drivers" {
  run initrd_modules
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  local mod present=()
  for mod in pata_atiixp isci wp512 hid_apple; do
    ! printf '%s\n' "$output" | command grep -qx "$mod" || present+=("$mod")
  done
  if ((${#present[@]})); then
    echo "initrd modules still include: ${present[*]}" >&2
    return 1
  fi
}

@test "every initrd module is protected by keep-modules.list" {
  run initrd_modules
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  local mod missing=() keep
  keep=$(sed -e 's/#.*//' -e 's/[[:space:]]//g' -e 's/-/_/g' "$REPO_ROOT/keep-modules.list" | command grep -v '^$')
  while IFS= read -r mod; do
    printf '%s\n' "$keep" | command grep -qx "$mod" || missing+=("$mod")
  done <<<"$output"
  if ((${#missing[@]})); then
    echo "not in keep-modules.list: ${missing[*]}" >&2
    return 1
  fi
}

@test "an operating-system without initrd-modules using this kernel evaluates with guix system build -d" {
  run guix system build -L "$CHANNEL" -d "$FIX/default-system.scm"
  [ "$status" -eq 0 ]
  [[ "${lines[-1]}" == /gnu/store/*.drv ]]
}
