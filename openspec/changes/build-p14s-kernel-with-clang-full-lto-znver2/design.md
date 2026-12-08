# Design

## Context

See proposal.md for motivation. Facts checked on this machine (2026-12-06):

- The package uses `customize-linux` and inherits linux-libre's build phases.
  The inherited `configure` phase runs `make olddefconfig` without
  `#:make-flags`, so a make flag alone does not reach Kconfig.
- Guix offers GCC up to 16.2.0 and clang/LLVM up to 23.1.x. The build
  currently gets the default GCC (14.3, as far as checked).
- Linux 7.3.6 `arch/x86/Kconfig.cpu` has no Zen option for 64-bit. Without
  `X86_NATIVE_CPU` (`-march=native`) the Makefile adds
  `-march=x86-64 -mtune=generic`; `KCFLAGS` comes later on the command line,
  so a `-march` there wins.
- `HAS_LTO_CLANG` needs `CC_IS_CLANG`, `LD_IS_LLD`, `AS_IS_LLVM` and LLVM's
  `nm` and `ar`: in practice `LLVM=1`.
- Level A runs QEMU with `-cpu host`. Level B uses Guix's `virtual-machine`
  record, which has no CPU field, so QEMU uses its default model (no BMI2,
  no MOVBE).
- The user uses no out-of-tree modules.
- The trimmed GCC build takes a median of 14.7 min (N=3,
  `docs/results/build-time.md`).

## Goals / Non-Goals

**Goals:**
- One toolchain for the whole kernel lifecycle: configuration tools, build,
  tests.
- Every optimization is observable on the artifact and justified by a number.
- Going back to the GCC build is a revert, not a rewrite.

**Non-Goals:**
- GCC LTO, ThinLTO, out-of-tree CPU patches (graysky/CachyOS `MZEN2`).
- Clang kCFI (`CONFIG_CFI_CLANG`) or other Clang-only hardening: a separate
  change if wanted.
- Out-of-tree module support.
- Running the kernel on pre-Zen 2 CPUs.

## Decisions

**D1. Clang/LLVM over newer GCC.** Mainline kernel LTO is Clang-only; GCC LTO
needs an out-of-tree patch set rebased on every kernel bump. Alternative: a
newer GCC (16.2) without LTO, a smaller change with likely smaller gain.
Rejected because it leaves LTO unreachable without patches.

**D2. Pin one LLVM major in `linux.scm`.** Native inputs name versioned
packages (`clang-23`, `lld-23`, `llvm-23`), not the unversioned defaults, so a
`guix pull` does not change the compiler silently. A toolchain bump is its
own commit with its own build and VM run. `update-linux.sh` never touches it.

*Chosen (task 1.2, 2026-12-06):* LLVM 23 (`clang-23`, `lld-23`, `llvm-23` from
`(gnu packages llvm)`, all 23.1.1), the newest major Guix offers. `guix
weather clang@23 lld@23 llvm@23`: 100 % substitutes (4 of 4) on
bordeaux.guix.gnu.org and ci.guix.gnu.org. Linux 7.3.6
`scripts/min-tool-version.sh` requires LLVM 17.0.1 on x86, so 23 is accepted.

**D3. Full LTO, not ThinLTO.** Chosen by the user: full LTO optimizes the
whole kernel as one module, the most cross-file inlining and dead-code removal
Clang offers. Cost: the final link runs as one serial, memory-heavy step, so
more cores do not shorten it. ThinLTO (parallel, cheaper link, slightly less
optimization) is rejected; it stays the fallback if full LTO breaks the
3-hour build limit or the machine's memory.

**D4. Toolchain and flags as environment variables, set in one phase before
`configure`.** The phase sets `LLVM=1` and `KCFLAGS=-march=znver2`. Make reads
environment variables as make variables, so they reach the inherited
`olddefconfig`, the build and `modules_install` without replacing those
phases. Alternative: `#:make-flags`. Rejected because the inherited configure
phase ignores it, and Kconfig would see GCC.

**D5. `-march=znver2` through `KCFLAGS`.** Mainline has no Zen option, and
`X86_NATIVE_CPU` targets the build host. `KCFLAGS` applies to built-in code
and modules alike. The kernel still compiles with `-mno-sse`/`-mno-avx`, so
the gain comes only from integer extensions (BMI/BMI2, POPCNT, MOVBE, ADX).
Fallback if it does not pay: drop the flag (or use `-mtune=znver2`, which
adds no instructions).

**D6. Configuration tools use the same toolchain.** `regenerate-defconfig.sh`
and `update-linux.sh` run `make` with `LLVM=1`, and `manifest-kernel.scm` adds
the same pinned clang, lld and llvm. Otherwise `olddefconfig` drops
`LTO_CLANG_FULL` and every option that depends on Clang. `trim.config` holds
`CONFIG_LTO_CLANG_FULL=y`.

**D7. Proof of what applied.** Clang, LLD and full LTO are Kconfig symbols:
`required-options.txt` checks them at configure time, `/proc/config.gz` shows
them at run time. `-march` is not a Kconfig symbol, so the post-build stage
disassembles `vmlinux` (from the `bzImage` with `extract-vmlinux`, or the
build output if available) and counts BMI2 instructions. A generic x86-64
build emits none; a `znver2` build emits some.

**D8. Level B CPU model.** Pass `-cpu EPYC-Rome` to the level B VM, falling
back to `-cpu host`. EPYC-Rome is the Zen 2 model, so the test means the same
on any Zen 2 or newer host. Whether `make-marionette` forwards extra QEMU
arguments to the `run-vm.sh` script is unverified; task 1 is a spike for it.
If it does not, wrap the VM's QEMU in a package that adds the option.

*Mechanism (task 1.3, 2026-12-06):* it does. Guix's `run-vm.sh` (from
`system-qemu-image/shared-store-script`) ends in `exec qemu … "$@"` and adds
no `-cpu` of its own, and `make-marionette` runs `(program . args)` from its
command list with its own options appended. So level B passes the model as
`(make-marionette (list #$%vm "-cpu" "EPYC-Rome") …)`; no QEMU wrapper is
needed. Verified with a copy of `level-b.scm` using that command (GCC kernel,
KVM on the Ryzen 7 PRO 4750U): the guest's `/proc/cpuinfo` reported
`model name : AMD EPYC-Rome Processor` with `bmi2`, and `smpboot` logged
`AMD EPYC-Rome Processor`. The unchanged test boots on `QEMU Virtual CPU
version 2.5+` (QEMU's default). Both runs log the same `init[1]: segfault … in
guile` early in the initrd and then pass, so that line predates this change.

**D9. Measurement gates shipping.** Baseline is the trimmed GCC kernel from
the open change (task 6.6 there). Three builds are compared where useful:
GCC, Clang+full LTO, Clang+full LTO+znver2, so each optimization's effect is
separate. Workloads: `perf bench sched messaging`, `perf bench syscall basic`,
`hackbench`, `fio` on a file on the LUKS root, plus the existing boot, idle
power and size metrics. If one is not packaged in Guix, the results file says
so and the next listed workload is used.

**D10. Post-build check follows the flag.** If D9 drops `-march=znver2`, the
BMI2 check and the level B CPU model requirement are removed with it in the
same change, so no check asserts a flag that is not set.

## Risks / Trade-offs

- [Clang/LLVM substitutes missing for the pinned version] → building LLVM
  locally takes hours; check `guix weather` for the pinned packages before
  choosing the major.
- [Full LTO link exhausts memory or pushes the build past 3 hours] → the
  final link is serial and its peak memory is recorded with the build time
  (task 3.2); if either fails, fall back to ThinLTO (D3).
- [Kernel bump needs a newer Clang than pinned] → the build fails at
  configure on the minimum-version check; bump the pin in its own commit.
- [Kernel crashes on a CPU without Zen 2 instructions, without a clear
  error] → the kernel's boot-time CPU check does not know about `KCFLAGS`.
  Accepted: the package targets one laptop; documented in the README.
- [VM tests no longer run on Intel or pre-Zen 2 hosts] → they skip with a
  reason, or fail with `VM_TESTS_REQUIRED=1`.
- [Benefit is within noise] → D9 drops the optimization; the change can end
  with Clang only, or be abandoned.
- [Clang-built kernel behaves differently (amdgpu, suspend, hibernate)] →
  level A covers s2idle and hibernation resume; manual checks repeat on the
  laptop before the system switches.
- [Build-time closure grows by clang, lld and llvm] → runtime closure of the
  kernel output is checked with `guix gc -R` against the GCC build.
- [Reproducibility] → one `guix build --check` of the package, recorded.

## Migration Plan

1. Archive `add-p14s-gen1-amd-kernel-channel` first; this change's specs add
   to its capabilities.
2. Build and run `scripts/verify.sh` with the Clang package.
3. Reconfigure the laptop; the previous system generation keeps the GCC
   kernel.
4. Rollback: boot the previous generation from GRUB or run
   `guix system roll-back`; in the repository, revert the toolchain commit.
   The rollback is exercised once as part of verification.
