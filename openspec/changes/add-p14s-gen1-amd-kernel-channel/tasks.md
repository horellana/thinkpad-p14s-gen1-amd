# Tasks

## 1. Baseline and module collection

- [ ] 1.1 Write `docs/measurement.md` with the D10 protocol (environment, workload, runs, median and p95) and verify every documented command runs as written on this machine
- [ ] 1.2 Measure the baseline with the current nonguix kernel (boot, idle battery power, kernel and modules size) and verify the results land in `docs/results/baseline.md` with method and number of runs
- [ ] 1.3 Document in `docs/modprobed-db.md` how the user installs and enables modprobed-db (in guix-home, outside this repo) to collect modules with and without the dock; verify the user confirms collection is running

## 2. Channel structure

- [x] 2.1 `git init` the repo, add `.guix-channel` with `(directory "channel")` and no dependencies, and an empty module `(thinkpad-p14s-gen1-amd packages linux)` under `channel/`; verify with `guix repl -L channel` that the module loads and that nothing outside `channel/` is on the channel load path
- [x] 2.2 Add `.guix-authorizations` with the user's GPG fingerprint, a `keyring` branch with their public key and a signed initial commit; verify with `guix git authenticate <commit> <fingerprint>`
- [x] 2.3 Document the channel introduction (commit and fingerprint) in `README.md` and verify it matches `git log --show-signature` for the initial commit
- [ ] 2.4 Write the project `CLAUDE.md` (layout, how to run tests, update workflow, English-only, signed commits, never edit version/hash by hand) and verify every command it lists runs as written

## 3. Kernel package (starting configuration)

- [x] 3.1 Write `required-options.txt` (required options from the `kernel-package` spec, including `HIBERNATION=y` and the i915/xe/nouveau/IPMI exclusions) and a test that, given a sample `.config` missing an option, fails naming it; verify the test fails first and passes once the check is implemented
- [x] 3.2 Generate the starting defconfig from Guix's `7.3-x86_64.conf` with the D4/D6 `=y` trims (Intel/NVIDIA GPUs, IPMI, LSMs, `DEBUG_INFO`), saved with `savedefconfig` as `p14s-gen1-amd.defconfig`; verify with the 3.1 check applied to the `.config` produced by `olddefconfig`
- [x] 3.3 Define `linux-thinkpad-p14s-gen1-amd` (D1: `customize-linux`, kernel.org 7.3.6 `#:source`, overridden `version`, `#:extra-version`, `#:defconfig`, the 3.1 phase); verify with `guix build -S` that the tarball matches kernel.org and with `guix show` that the version is the tarball's
- [x] 3.4 Build with `guix build -L . linux-thinkpad-p14s-gen1-amd`, timing it per `docs/measurement.md`; verify it finishes and record the time in `docs/results/`
- [x] 3.5 Write the `.scm` update header (how to update: only via `scripts/update-linux.sh`) and verify it describes the script's real commands

## 4. Trimming with localmodconfig

- [x] 4.1 Write `keep-modules.list`, `trim.config` (D4) and `scripts/regenerate-defconfig.sh` (Guix base config → modprobed-db ∪ keep list → `localmodconfig` → `trim.config` → `olddefconfig` → `savedefconfig`); verify with a test that a module only in the keep list stays enabled and one absent from both is disabled
- [ ] 4.2 Regenerate the defconfig with the real modprobed-db list (needs weeks of collection, task 1.3) and verify the 3.1 phase passes and `.config` meets the `kernel-config` spec (no `DEBUG_INFO`, `CONFIG_LSM="landlock,yama"`, no foreign GPUs)
- [ ] 4.3 Build the trimmed defconfig timing it; verify the median is ≤ 3 h and record the result against 3.4

## 5. Update script

- [x] 5.1 Pin under `keys/` the OpenPGP keys of the kernel.org developers who sign stable releases and document their fingerprints; verify `gpg --verify` accepts the 7.3.6 signature with that keyring
- [x] 5.2 Implement `scripts/update-linux.sh` (D9) with tests for: already up to date (no changes, exit 0), new patch release, series jump (lists new symbols), invalid signature (non-zero exit, repo unchanged), network timeout (non-zero exit, repo unchanged) and `--no-build`; verify the tests fail first and pass afterwards
- [x] 5.3 Run the real script against kernel.org; verify it leaves the package at `latest_stable` and the default build finishes and reports its time

## 6. System integration and hardware verification

- [x] 6.1 Write `scripts/smoke-check.sh` (`kernel-verification` spec) (D11) with tests simulating a wrong `uname -r`, a firmware failure, a tolerated iwlwifi fallback, an unreadable kernel log and a cpufreq driver other than `acpi-cpufreq`; verify each case fails or passes as specified
- [x] 6.2 Write `docs/manual-checks.md` (s2idle suspend, USB dock RTL8153 and ASM1153, hibernation once configured) with a pass criterion per check
- [x] 6.3 Document in `docs/install.md` the channel declaration in guix-home (`home-channels-service-type`), `channels.lock` with `guix time-machine`, and the `(kernel ...)` change in `/etc/config.scm`; verify with `guix system build -L . <copy of config.scm>` that the documented configuration builds without initrd module errors
- [ ] 6.4 The user publishes the channel, runs `guix pull` and reconfigures; verify the pull authenticates the channel and `scripts/smoke-check.sh` exits 0
- [ ] 6.5 Complete `docs/manual-checks.md` on the machine and exercise the rollback once (previous GRUB generation and `guix system roll-back`); verify the system returns to nonguix's kernel
- [ ] 6.6 Measure the custom kernel with the 1.1 protocol and verify `docs/results/comparison.md` contains both kernels with method and runs
- [ ] 6.7 Make the smoke check's Docker check optional (`SKIP docker` when `SMOKE_DOCKER_IMAGE` is unset, exit code unaffected) and document in `docs/install.md` section 4 that nonguix's `linux-firmware` lacks `regulatory.db`, so the firmware list needs `wireless-regdb`; verify the tests fail first and pass afterwards, and that `scripts/smoke-check.sh` on the laptop reports `SKIP docker` and `PASS firmware`

## 7. Automated VM verification and pipeline

- [x] 7.1 Add the virtio/9p modules (=m) to the defconfig, `keep-modules.list` and `required-options.txt`; verify the `kernel-config` "VM drivers present as modules" scenario with the checker on the expanded `.config`
- [x] 7.2 Implement the level A VM test (initramfs generator, QEMU runner, in-guest checks) with tests for the harness logic (result parsing, timeout, missing-driver FAIL) that run without a built kernel; verify the harness tests fail first and pass afterwards
- [x] 7.3 Implement the level B Guix system test (marionette) with the offline Docker image; verify it evaluates (`guix build -d`) without a built kernel
- [x] 7.4 Implement `scripts/verify.sh` (D12) with tests for stage order, stop on failure, `--from/--to` and timing records using stubbed stages; verify they fail first and pass afterwards
- [x] 7.5 Run `scripts/verify.sh` end to end on this machine (includes the timed kernel build); verify every stage passes and the build time is recorded in `docs/results/`
- [ ] 7.6 Update `CLAUDE.md`, `README.md` and `docs/manual-checks.md` so manual checks only list what the VMs cannot cover; verify each documented command runs

## Workflow follow-up

- Later changes: own firmware and microcode; enable hibernation in the system (`resume=`, `resume_offset`); substitutes.
- Archive the change once the user accepts the hardware verification.
