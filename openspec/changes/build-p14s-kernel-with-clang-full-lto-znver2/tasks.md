# Tasks

## 1. Prerequisites and spikes

- [ ] 1.1 Confirm `add-p14s-gen1-amd-kernel-channel` is archived (its specs are in `openspec/specs/`) and its task 6.6 GCC measurement exists; verify with `openspec list --specs` and `docs/results/comparison.md`
- [ ] 1.2 Choose the LLVM major to pin (D2): the newest one whose `clang-N`, `lld-N` and `llvm-N` have substitutes and that 7.3's minimum Clang version accepts; verify with `guix weather clang-N lld-N llvm-N` and record the choice in design.md
- [ ] 1.3 Spike D8: check whether `make-marionette` passes extra QEMU arguments (e.g. `-cpu EPYC-Rome`) to Guix's `run-vm.sh`; verify by booting the level B VM with the option and reading the guest's `/proc/cpuinfo` model name, and record the mechanism in design.md

## 2. Configuration tools use the Clang toolchain

- [ ] 2.1 Add the pinned clang, lld and llvm to `manifest-kernel.scm` and make `regenerate-defconfig.sh` run `make` with `LLVM=1`, failing with a message if the toolchain is missing; verify with unit tests (stubbed `make` receives `LLVM=1`; missing clang fails and writes no defconfig) red then green
- [ ] 2.2 Make `update-linux.sh` run its series-jump `olddefconfig`/`listnewconfig`/`savedefconfig` with `LLVM=1`; verify with a unit test on the stubbed `make` arguments, red then green
- [ ] 2.3 Add `CONFIG_LTO_CLANG_FULL=y` to `trim.config` and `CONFIG_CC_IS_CLANG=y`, `CONFIG_LD_IS_LLD=y`, `CONFIG_LTO_CLANG_FULL=y`, `CONFIG_LTO_CLANG_THIN=n`, `CONFIG_X86_NATIVE_CPU=n` to `required-options.txt`; verify `required-options-content.bats` covers them, red then green
- [ ] 2.4 Regenerate the defconfig with `scripts/regenerate-defconfig.sh` (never by hand); verify the slow test shows `olddefconfig` on the real 7.3.6 source with `LLVM=1` yields `CONFIG_LTO_CLANG_FULL=y` and passes the required-options check, and that without `LLVM=1` the check fails naming the three toolchain options
- [ ] 2.5 Document `LLVM=1` and the pinned toolchain in `CLAUDE.md` (Regenerating the defconfig, Tests) and verify every changed command runs as written

## 3. Package built with Clang, full LTO and znver2

- [ ] 3.1 In `linux.scm`, add the pinned clang, lld and llvm to native inputs and a phase before `configure` that sets `LLVM=1` and `KCFLAGS=-march=znver2` (D4, D5); verify with `channel-static.bats`/`package-eval.bats` tests (native inputs name the pinned versions; the phase exists before `configure`; no `-march=native` anywhere in `channel/`) red then green
- [ ] 3.2 Build the package; verify the build log shows `clang` and `ld.lld` invocations with `-march=znver2`, the output's `.config` (or `/proc/config.gz` in level A) has the three toolchain options, and record the build time and the peak memory of the final link as a first data point
- [ ] 3.3 Document in `README.md` the toolchain, the Zen 2-only CPU requirement and that out-of-tree modules are unsupported (they would need `LLVM=1` and the pinned Clang); verify the text names the pinned version from `linux.scm`

## 4. Post-build proof of Zen 2 code generation

- [ ] 4.1 Add the BMI2 instruction count to `scripts/stages/post-build` (D7); verify with unit tests using a fixture image with BMI2 instructions (PASS with count) and one without (FAIL, non-zero exit), red then green
- [ ] 4.2 Run `scripts/verify.sh --from post-build --to post-build` on the 3.2 build; verify it reports PASS with a non-zero count

## 5. VM tests on a Zen 2 guest CPU

- [ ] 5.1 Give level B the Zen 2 CPU model by the mechanism from 1.3, and make both levels skip (or fail with `VM_TESTS_REQUIRED=1`) when the host cannot provide it; verify with unit tests on the runner arguments and the skip message, red then green
- [ ] 5.2 Run `scripts/verify.sh --from vm-a --to vm-b`; verify all level A checks (including s2idle and hibernation resume) and level B (Docker) pass on the Clang kernel

## 6. Whole-pipeline and artifact checks

- [ ] 6.1 Run `scripts/verify.sh` from `unit` to `vm-b`; verify every stage passes and the TSV lands in `docs/results/`
- [ ] 6.2 Compare the runtime closure of the Clang and GCC kernel outputs with `guix gc -R`; verify no clang, lld or llvm store item is referenced and record the result
- [ ] 6.3 Run `guix build --check` once on the package; verify and record whether the rebuild is bit-identical

## 7. Measurement and decision

- [ ] 7.1 Add the kernel-bound workloads (D9) to `docs/measurement.md`; verify every documented command runs as written on this machine and that a missing Guix package is noted with its replacement
- [ ] 7.2 Measure GCC, Clang+full LTO and Clang+full LTO+znver2 kernels with the protocol (benchmarks, boot, idle power, size; build time N=3); verify `docs/results/toolchain-comparison.md` has environment, workload, N, raw values, median and p95 for each
- [ ] 7.3 Apply the gate: drop `-march=znver2` (and with it the 4.1 check and the 5.1 CPU model, per D10) or full LTO if it shows no benefit beyond noise or a regression; verify the decision and its numbers are recorded in the results file and the tests match the shipped flags

## 8. Laptop rollout and rollback

- [ ] 8.1 Reconfigure the laptop with the shipped kernel and run `scripts/smoke-check.sh` and `docs/manual-checks.md`; verify every check passes and `/proc/version` names clang and LLD
- [ ] 8.2 Exercise the rollback once (previous GRUB generation and `guix system roll-back`); verify the system returns to the GCC kernel and `uname -r` and `/proc/version` show it

## Workflow follow-up

- Archive this change after `add-p14s-gen1-amd-kernel-channel` is archived and review passes.
- Verify the archived specs contain the added requirements, or none of the `-march` ones if 7.3 dropped the flag.
