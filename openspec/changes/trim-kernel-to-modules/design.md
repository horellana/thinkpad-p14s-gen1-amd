# Design

## Context

`regenerate-defconfig.sh` runs `localmodconfig` on Guix's configuration. That removes
modules that were never loaded, but leaves every built-in option. The list of loaded
modules cannot show a built-in driver, so today there is no evidence of which ones are
used.

Measured on 7.3.11: image 14.7 MB, 302 modules with 15 MB, 189 loaded, 19.6 MB of
kernel code in memory, 290 built-in components that could name a module.

## Goals / Non-Goals

**Goals:** less code loaded and less code that can be attacked; faster builds; every
exception written down.

**Non-Goals:** freeing noticeable memory. All the kernel's code is under 0.1 % of this
laptop's 32 GB.

## Decisions

### D1. Two steps, with evidence in between

1. **Everything as modules.** `yes2modconfig`, a target of the kernel itself, turns
   every built-in option that can be a module into one. Nothing is removed yet.
2. **Remove what was not used.** With that kernel, `modprobed-db` sees the drivers that
   used to be hidden. After some days of normal use, `localmodconfig` removes the rest.

Removing by hand from the start was rejected: many of the 290 names do not say whether
the laptop needs them.

### D2. What stays built in

A list, `builtin-options.list`, with a reason per line. It starts with:

- `ext4`: Guix's initrd does not load a module for it. Other boot drivers can be modules
  if they are in the package's `base-initrd-modules`, as `dm-crypt` is today.
- What the first program or the console needs before modules can load.
- What a required feature forces to be built in.

`nvme` and `xhci-pci` are already named for the initrd, so they are candidates for
modules. If the laptop does not boot with one, it returns to the list.

### D3. Options that cannot be modules

They are removed in groups, one commit each, so that a problem can be traced:

1. Hypervisors that run this system as a guest, except KVM, which the VM tests use.
2. Intel and other processors and chipsets.
3. Buses and devices of servers, tablets and Chromebooks.
4. Kernel debugging and tracing.
5. Old interfaces.

Not removed without asking: 32-bit programs (Steam and Wine need them), function tracing
and `BPF` (diagnostic tools), and hibernation. Security protections are never cut for
size.

### D4. Limits

A file holds the largest allowed number of built-in options and modules, set to the
result plus a small margin. Automatic updates to a new series stop when it is exceeded,
like for a lost option.

### D5. Tested on the laptop before it is published

VM tests do not have the laptop's hardware. Each step is built, started by the
maintainer and checked by hand, with the previous generation as the way back.

## Risks / Trade-offs

- [The laptop does not boot] -> the previous generation in the boot menu; VM level A and
  B run first.
- [Something used once a year is missing] -> `keep-modules.list`; the maintainer reviews
  the list of what is removed before step 2.
- [A module does not load by itself] -> manual checks; the option returns to the list.
- [Boot could take longer with more modules] -> measured with `scripts/measure.sh`, if
  it is merged by then.

## Migration Plan

Step 1 is published as its own kernel. Step 2 follows after the days of use. Rollback:
revert the defconfig commit.

It does not depend on the CI changes, but `reuse-built-kernels` makes its iterations
cheaper. D4 needs `publish-kernel-updates-automatically` only to stop the updates.
