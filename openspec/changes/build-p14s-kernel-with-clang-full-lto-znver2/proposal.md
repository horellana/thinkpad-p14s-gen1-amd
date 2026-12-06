# Proposal

## Why

`linux-thinkpad-p14s-gen1-amd` is built with Guix's default GCC for generic
x86-64 and without link-time optimization. The kernel runs on one known CPU
(Ryzen 7 PRO 4750U, Zen 2), so a newer compiler, full LTO and Zen 2 code
generation may make it faster. The gain is unproven: this change ships the
build only if a measurement against the trimmed GCC kernel shows a benefit
beyond noise.

## What Changes

- Build the kernel with a pinned Clang/LLVM toolchain (clang, lld and the LLVM
  binary utilities of one major version) instead of the default GCC.
- Enable Clang full LTO (`CONFIG_LTO_CLANG_FULL=y`). ThinLTO is not used.
- Generate code for Zen 2 with `-march=znver2`. `-march=native`
  (`X86_NATIVE_CPU`) is never used; mainline has no Zen option and no
  out-of-tree CPU patch is applied.
- Configuration tools (defconfig regeneration, the series-jump
  `olddefconfig` in `update-linux.sh`, the slow tests) evaluate Kconfig with
  the same toolchain, so options that depend on Clang survive.
- The required-options list asserts Clang, LLD and full LTO; the build fails
  if they are missing.
- The post-build stage checks that the kernel image contains Zen 2-only
  instructions.
- **BREAKING**: the kernel runs only on CPUs with the Zen 2 instruction set
  or a superset. The Guix System VM test (level B) runs with a Zen 2 guest CPU
  model, and the VM tests need a Zen 2 or newer host.
- **BREAKING**: out-of-tree modules must be built with `LLVM=1` and the same
  Clang major version. The user uses none; supporting them is out of scope.
- Measure benchmark results, boot, idle power and build time against the
  trimmed GCC kernel. If `-march=znver2` (or full LTO) shows no benefit beyond
  noise, that part is dropped before shipping.

## Capabilities

The capabilities below are defined by the open change
`add-p14s-gen1-amd-kernel-channel` and are not yet in `openspec/specs/`. This
change must be archived after that one. Its deltas only add requirements, so
they apply on top of the archived specs without rewriting them.

### New Capabilities

None.

### Modified Capabilities

- `kernel-package`: built with a pinned Clang/LLVM toolchain and Zen 2 code
  generation; the required options include Clang, LLD and full LTO.
- `kernel-config`: full LTO is part of the configuration and survives
  regeneration and series-jump updates.
- `kernel-verification`: a toolchain comparison against the trimmed GCC
  kernel, including build time, decides whether `-march=znver2` and full LTO
  ship.
- `vm-verification`: VM guests use a Zen 2 CPU model; post-build checks
  prove Zen 2 code generation.

## Impact

- `channel/thinkpad-p14s-gen1-amd/packages/linux.scm`: native inputs and a
  phase that sets the toolchain and compiler flags.
- `channel/.../aux-files/required-options.txt`, `trim.config`, the
  regenerated defconfig.
- `scripts/regenerate-defconfig.sh`, `scripts/update-linux.sh`,
  `manifest-kernel.scm`, `scripts/vm/level-b.scm`,
  `scripts/stages/post-build`.
- Unit, integration, slow and VM tests that inspect the package, the
  regeneration and the VM runners.
- Build-time closure grows by clang, lld and llvm (from substitutes; building
  LLVM locally takes hours). The kernel output's runtime closure is expected
  to stay the same.
- Build time rises with full LTO (its final link is serial and memory-heavy);
  measured, not assumed.
- `docs/measurement.md` and `docs/results/` gain the toolchain comparison.
