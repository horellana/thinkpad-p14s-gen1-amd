# Proposal

## Why

The ThinkPad P14s Gen 1 AMD currently boots nonguix's `linux` (7.2.12, a series
already EOL on kernel.org). It lags behind the latest stable release, builds
~6500 modules this machine never uses, and makes the kernel depend on nonguix.
We want a vanilla kernel.org kernel, always on the latest stable release,
configured only for this model and distributed as a signed Guix channel of our own.

## What Changes

- New Guix channel repository `thinkpad-p14s-gen1-amd` (this directory, published
  on GitHub) with `.guix-channel`, `.guix-authorizations`, a `keyring` branch and
  a channel introduction signed with the user's GPG key. No nonguix dependency.
- New package `linux-thinkpad-p14s-gen1-amd` in module
  `(thinkpad-p14s-gen1-amd packages linux)`: source = kernel.org tarball, built
  with `customize-linux` on top of Guix's `linux-libre` only for its build
  phases; `EXTRAVERSION` = `p14s-gen1-amd`.
- Versioned defconfig `p14s-gen1-amd.defconfig`, trimmed to the hardware with
  `localmodconfig` (modprobed-db + a keep list), without `DEBUG_INFO`/BTF, LSMs
  reduced to `landlock,yama`, `HIBERNATION=y` kept.
- A build phase that fails when a required option is missing from `.config`.
- A tool to regenerate the trimmed defconfig on demand.
- `scripts/update-linux.sh`: detects `latest_stable` on kernel.org (series jumps
  included), verifies the PGP signature, recomputes the hash, rewrites the `.scm`,
  runs `olddefconfig` and builds by default (`--no-build` to skip).
- Post-boot smoke checks on the real hardware and a measurement protocol with
  nonguix's kernel as the baseline.
- Automated VM verification on QEMU/KVM at two levels: (A) the kernel booted with
  a minimal test initramfs on emulated NVMe and xHCI, no virtio; (B) a Guix
  System test (`gnu tests`, marionette) booting a full system with this kernel.
  Level B needs the virtio and 9p drivers built as modules.
- `scripts/verify.sh`: one entry point running every automated stage in order
  (unit, integration, slow, timed build, post-build checks, system build, VM A,
  VM B) and recording timings.
- Documentation for declaring the channel in guix-home and using it from
  `/etc/config.scm`, plus a project `CLAUDE.md` with the repository conventions.
- Everything in the repository (code, docs, commit messages) is written in English.

Out of scope: firmware and microcode (still from nonguix at the system level),
substitutes, `-march`/CPU tuning, enabling hibernation in the system
(`resume=`), and editing or reconfiguring `/etc/config.scm` or guix-home.

## Capabilities

### New Capabilities
- `guix-channel`: structure, authentication and consumption of the `thinkpad-p14s-gen1-amd` channel.
- `kernel-package`: the `linux-thinkpad-p14s-gen1-amd` package (source, version, identity in `uname -r`, required-options check).
- `kernel-config`: the model-specific trimmed defconfig, its generation with `localmodconfig` and its maintenance across versions.
- `kernel-update`: automatic update to kernel.org's latest stable release with signature verification.
- `kernel-verification`: smoke checks on the real hardware and measurement protocol against the baseline.
- `vm-verification`: automated boot tests of the kernel and of a Guix System using it under QEMU/KVM, and the staged verification pipeline.

### Modified Capabilities
<!-- None: the project has no existing specs. -->

## Impact

- New code only in this repository (`thinkpad-p14s-gen1-amd/packages/linux.scm`,
  defconfig, module lists, `scripts/`, docs, `CLAUDE.md`).
- Dependencies: the `guix` channel (`customize-linux`, `linux-libre`); kernel.org
  (tarballs and signatures). None from nonguix in the channel.
- System (applied by the user, not by this change): channel declaration in
  guix-home's `home-config.scm`, `channels.lock`, `(kernel ...)` in
  `/etc/config.scm`. Firmware keeps coming from nonguix.
- Cost: every update builds the kernel locally (accepted limit: 3 h); it also
  rebuilds after a `guix pull` that changes the toolchain, hence the lock file.
- Security: the channel ships code that runs as root; signed commits and
  kernel.org PGP verification are mandatory.
