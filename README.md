# thinkpad-p14s-gen1-amd

A GNU Guix channel that ships `linux-thinkpad-p14s-gen1-amd`: a vanilla
kernel.org kernel, always on the latest stable release, with a configuration
trimmed for a ThinkPad P14s Gen 1 AMD (Renoir). It does not depend on nonguix
or on Guix's configuration for the current series.

- Source: the kernel.org tarball (no deblobbing, no patches).
- Configuration: a versioned defconfig in this repository. The build only reads
  it. A build phase checks `required-options.txt` against the generated
  `.config` and fails within minutes if a required option is missing.
- Every option that can be a module is one, except those listed with a reason in
  `builtin-options.list`.
- Trimmed: modules not used on this machine are removed (collected with
  modprobed-db plus `keep-modules.list`), no Intel/NVIDIA GPUs, no IPMI, no
  `DEBUG_INFO`, `CONFIG_LSM="landlock,yama"`. Drivers that used to be built in
  are now modules and are not removed yet.
- `/proc/config.gz` exists only after `sudo modprobe configs`.
- `/dev/sg*` (CD writing, `sg_*` tools) exists only after `sudo modprobe sg`.
- Distributed as an authenticated channel: commits are GPG-signed and
  `.guix-authorizations` names the signing key.

Firmware (`linux-firmware`) and microcode (`microcode-initrd`) still come from
nonguix at the system level, in `/etc/config.scm`. Packaging them here is out of
scope.

## Use

Add the channel to your channels (see `docs/install.md` for the guix-home
form), using this introduction so `guix pull` authenticates it:

```scheme
(channel
  (name 'thinkpad-p14s-gen1-amd)
  (url "https://github.com/horellana/thinkpad-p14s-gen1-amd")
  (branch "master")
  (introduction
   (make-channel-introduction
    "9c49ca2256e0bed8841ff0986bffc6c119c2dd3c"
    (openpgp-fingerprint
     "8D21 3830 A8C5 37BD 9C68  3D31 DDD6 A68B 1976 7006"))))
```

Then `guix pull`, and in `/etc/config.scm`:

```scheme
(use-modules (thinkpad-p14s-gen1-amd packages linux))
;; ...
(kernel linux-thinkpad-p14s-gen1-amd)
```

Full steps, version pinning and rollback: `docs/install.md`.

To try it from a checkout without publishing:

```sh
guix build -L "$PWD/channel" linux-thinkpad-p14s-gen1-amd
```

Run it from the repository root. `-L` must be an absolute path: the package's
`local-file`s resolve against the load path, and a relative `-L channel` fails
with `canonicalize-path: No such file or directory`.

## Layout

```
.guix-channel            (channel (version 0) (directory "channel")), no dependencies
.guix-authorizations     key allowed to sign commits
channel/                 only Guile modules and their aux files (what guix pull compiles)
  thinkpad-p14s-gen1-amd/packages/linux.scm       package; %linux-version and %linux-hash
  thinkpad-p14s-gen1-amd/packages/aux-files/      defconfig, required-options.txt,
                                                  check-required-options.sh
scripts/                 update-linux.sh, regenerate-defconfig.sh,
                         modules-by-default.sh, smoke-check.sh,
                         verify.sh (stages/), vm/ (VM tests), firmware-allowlist.txt,
                         export-kernel.sh, make-substitute-site.sh, newest-guix.sh,
                         check-newest-guix.sh
keys/                    pinned kernel.org signing keys (kernel-org.gpg),
                         signatures/ (verified linux-<version>.tar.sign per version) and
                         substitutes.pub (kernel substitutes)
keep-modules.list        modules kept regardless of what modprobed-db saw
builtin-options.list     options that stay built in, with the reason for each
trim.config              =y cuts applied when regenerating the defconfig
manifest.scm             tools for tests (manifest-kernel.scm may add the slow-test tools)
tests/                   bats: unit/, integration/, vm/, stubs/, fixtures/, helpers/
ci/                      Guix and image pins and scripts for GitHub Actions (see docs/ci.md)
ci/*.txt                 skipped versions and accepted option losses of the updates
.github/workflows/       ci.yml, kernel-build.yml, kernel-update.yml,
                         kernel-newest-guix.yml, build-spike.yml
docs/                    install, ci, substitutes, kernel-updates, measurement, modprobed-db,
                         manual-checks, results/
openspec/                specs, design and tasks of the change
```

## Updating the kernel

Updates are meant to be automatic: a daily workflow takes new kernel.org
releases, so that the laptop only needs `guix pull` and
`guix system reconfigure`. It is active, but no real update has gone through it
yet. How to pause it, skip a
version and go back: [docs/kernel-updates.md](docs/kernel-updates.md).

By hand, only with `scripts/update-linux.sh`. It reads kernel.org's
`latest_stable` (or takes `--to VERSION`), verifies the PGP signature against
`keys/` (keeping it in `keys/signatures/`), rewrites the version and hash, and
builds. On a new series it also makes a module of every option that can be one
and is not in `builtin-options.list`. Never edit `%linux-version` or
`%linux-hash` by hand.

## Regenerating the defconfig

Until step 2 of the change `trim-kernel-to-modules` (removing unused drivers)
has been reviewed, keep every driver:

```sh
scripts/regenerate-defconfig.sh --keep-unused --source <kernel tree> \
  --base channel/thinkpad-p14s-gen1-amd/packages/aux-files/p14s-gen1-amd.defconfig
```

`scripts/regenerate-defconfig.sh --modules <modprobed-db file> --source <kernel tree>`
removes drivers. Read `docs/modprobed-db.md`, section 5, before running it.

## Initrd modules

The package declares its own initrd module list instead of inheriting
linux-libre's: `nvme dm-crypt xhci_pci usbhid hid-generic` for the laptop boot
and `virtio_pci virtio_blk virtio_net virtio_console 9pnet_virtio 9p cirrus-qemu`
for VMs, so a default Guix `operating-system` and Guix test VMs build with it.

## Verification

- Everything in order: `scripts/verify.sh [--from STAGE] [--to STAGE]`. Stages:
  `unit integration slow build post-build system-build vm-a vm-b`; it stops at
  the first failure and writes timings to `docs/results/verify-*.tsv`. Starting
  after `build` needs `VERIFY_KERNEL_OUT` (or an already built kernel).
- Automated: bats tests, see `CLAUDE.md` for the commands.
- VM tests (`tests/vm`, tags `vm`, `level-a`, `level-b`): boot the built kernel
  under QEMU/KVM (level A) and as a Guix System with Docker (level B):
  `VM_KERNEL_OUT=<kernel output> guix shell -m manifest.scm -- bats -r tests/vm --filter-tags vm,level-a`.
  They skip without `VM_KERNEL_OUT` or `/dev/kvm`; `VM_TESTS_REQUIRED=1` turns
  the skip into a failure. Level A takes `VM_A_*` overrides, see
  `scripts/vm/run-level-a.sh`; `VM_A_ACCEL=tcg` makes that script emulate the
  guest instead of using KVM.
- Build cores: this machine's guix-daemon runs with `--cores=2`. Set
  `KERNEL_BUILD_CORES` (default `nproc`; also `GUIX_BUILD_OPTIONS=--cores=N`)
  to build faster; the repository scripts apply it through
  `GUIX_BUILD_OPTIONS`. Plain `guix build` calls need `--cores=N`.
- After booting the kernel: `sudo -v`, then `scripts/smoke-check.sh`.
  The check uses `sudo -n dmesg`, and without a fresh sudo timestamp it reports
  "a password is required". The Docker check is optional: with
  `SMOKE_DOCKER_IMAGE` unset or empty it prints `SKIP docker: <reason>` and the
  exit code is unaffected; with `SMOKE_DOCKER_IMAGE=<local image>` it runs that
  image offline (`--network none`, `--pull=never`; the image is never pulled)
  and a failure fails the run. Containers are covered by the VM tests.
- Manual (hardware the VMs cannot cover): `docs/manual-checks.md`.
- Performance claims: only through `docs/measurement.md`; results in `docs/results/`.

## CI

GitHub Actions runs on pull requests to `master` and on pushes to `master`:
channel authentication, then the `unit`, `integration` and `slow` stages of
`scripts/verify.sh`, on a pinned Guix (`ci/channels.lock`). A push to `master`
skips those stages if the same commit passed them in its pull request. The VM
tests of `scripts/verify.sh` stay local; only the kernel update and newest-Guix
workflows boot a kernel in CI, emulated.

Changes that affect the kernel are also built and checked in CI, and from
`master` the kernel is published as a signed Guix substitute for the
maintainer's laptop, for CI's pinned Guix and for the newest one. With another
Guix revision the kernel may be compiled instead; check with
`guix build -n linux-thinkpad-p14s-gen1-amd`. You do not need it to use the channel: without it, Guix
compiles the kernel. Authorizing its key would trust its holder with any
package, not only the kernel; read [docs/substitutes.md](docs/substitutes.md)
first.

Topic branches merge straight into `master`. Merge locally (fast-forward or
`git merge -S`) and push; do not use GitHub's merge buttons. Their commits are
signed by GitHub's key, which `.guix-authorizations` does not list, so
`guix pull` of the channel would fail authentication.

Workflows, pins and repository settings: `docs/ci.md`.
