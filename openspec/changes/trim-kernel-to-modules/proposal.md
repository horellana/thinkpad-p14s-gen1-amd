# Proposal

## Why

The maintainer wants the smallest kernel that serves this laptop, with its features as
modules that load only when needed. Today's trim removes unused modules but never looks
at what is built in. Kernel 7.3.11 has 303 options as modules and 2,297 built in. It
carries, always loaded, drivers for hardware that the laptop does not have: Xen, Intel
and VIA chipsets, RapidIO, FDDI, PATA disks, old framebuffers and tablet power chips.

## What Changes

- Everything that can be a module becomes one, except a short list with a reason for
  each entry, such as the root file system.
- Built-in drivers go through the same filter as modules: what this laptop does not use
  and is not in `keep-modules.list` is not built.
- Features that cannot be modules are reviewed in groups and removed when they serve
  hardware, hypervisors or debugging that is not used here.
- A check keeps the result small when a new kernel series brings new options.
- Sizes, build time, boot time and memory are measured before and after.

Out of scope: Clang and LTO, a custom initrd, and removing `MODULES` support.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `kernel-config`: modules by default, and the trim covers built-in options. This
  capability comes from `add-p14s-gen1-amd-kernel-channel`.

## Impact

- `scripts/regenerate-defconfig.sh`, `scripts/update-linux.sh`, the defconfig, `trim.config`,
  `keep-modules.list`, `required-options.txt`, the initrd module list in `linux.scm`,
  the VM tests, `docs/`.
- Hardware that was never used here and is not in the keep list will not work until its
  module is added and the kernel is built again.
