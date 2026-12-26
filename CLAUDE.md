# CLAUDE.md

Guix channel `thinkpad-p14s-gen1-amd`: package `linux-thinkpad-p14s-gen1-amd`
(vanilla kernel.org kernel trimmed for a ThinkPad P14s Gen 1 AMD). See
`README.md` for the overview and `openspec/` for specs, design and tasks.

## Layout

- `channel/` contains only Guile modules and their aux files. `guix pull`
  compiles every `.scm` under it, so no manifests, tests or scripts there. Every
  file a `local-file` refers to lives under `channel/`.
  - `channel/thinkpad-p14s-gen1-amd/packages/linux.scm`: the package.
  - `channel/thinkpad-p14s-gen1-amd/packages/aux-files/`: defconfig,
    `required-options.txt`, `check-required-options.sh`.
- `scripts/`: `update-linux.sh`, `regenerate-defconfig.sh`,
  `modules-by-default.sh`, `smoke-check.sh`,
  `verify.sh` (with `stages/`), `vm/` (level A and B VM tests),
  `firmware-allowlist.txt`, `authenticate-channel.sh`,
  `plan-kernel-update.sh`, `pick-kernel-update.sh`,
  `prepare-kernel-update.sh`, `offered-version.sh`, `checkout-kernel-update.sh`,
  `wait-for-narinfo.sh`, `report-kernel-run.sh`,
  `compare-kernel-options.sh`, `check-kernel-update.sh`,
  `commit-kernel-update.sh`, `advance-channel.sh`, `report-kernel-update.sh`
  (the automatic kernel update, see `docs/kernel-updates.md`),
  `wait-for-artifact.sh` (waits for the uploaded site before a deployment),
  `commit-already-tested.sh` (did a pull request run already pass for this
  commit), `reuse-kernel.sh` (gets an already built kernel into the store),
  `export-kernel.sh` (built kernel to an archive and its description),
  `confirm-kernel.sh` (finds a second build with the same hash),
  `make-substitute-site.sh` (signs it and lays out the static substitute site),
  `newest-guix.sh` (resolves Guix's newest commit and writes a `guix` that runs
  it), `check-newest-guix.sh` (does the site offer the kernel that it computes),
  `lib/` (shell and Guile helpers; `site-index.sh` and `site-index.html` write
  the site's page). See `docs/ci.md` and `docs/substitutes.md`.
- `ci/` (Guix pins and scripts for GitHub Actions: `channels.lock`,
  `image.lock`, `setup-guix.sh`, `build-image.sh`, `image-manifest.scm`, and
  the lists `skipped-kernel-versions.txt` and `accepted-lost-options.txt`) and
  `.github/workflows/` (`ci.yml`, `kernel-build.yml`, `kernel-update.yml`,
  `kernel-newest-guix.yml`, `build-spike.yml`). Not
  under `channel/`: `guix pull` of this channel compiles every `.scm` there.
- `keys/` (kernel.org keyring; `keys/signatures/` holds the verified
  `linux-<version>.tar.sign` per version; `keys/substitutes.pub` is the public
  key of the kernel substitutes), `keep-modules.list`, `builtin-options.list`,
  `trim.config`,
  `manifest.scm`, `tests/`, `docs/`, `openspec/`.
- No nonguix imports anywhere in `channel/`.

## Tests

Tools come from `manifest.scm` (bats, shellcheck, ...).

- Unit (no daemon, no network):
  `guix shell --pure -m manifest.scm -- bats -r tests/unit`
- Integration (needs system `guix` and its daemon, no network):
  `guix shell -m manifest.scm -- bats -r tests/integration --filter-tags '!slow'`
- Slow (real kernel source; runs `make *defconfig`/`localmodconfig`/`yes2modconfig`, never
  compiles the kernel, never downloads; skips with a message if the variable is
  unset):
  `KERNEL_SOURCE_TARBALL=<path> guix shell -m manifest.scm -m manifest-kernel.scm -- bats -r tests/integration --filter-tags slow`
  `guix build -S -L "$PWD/channel" linux-thinkpad-p14s-gen1-amd` prints a
  usable tarball path.
  `tests/integration/kernel-option-losses.bats` also reads
  `KERNEL_NEXT_SOURCE_TARBALL` (the next series' tarball, optional, no default);
  unset or not a file, it skips.

- VM (`tests/vm`, tags `vm`, `level-a`, `level-b`): boots the built kernel under
  QEMU/KVM. Level A is a minimal initramfs with ten guest checks (LUKS on
  NVMe, LSM, containers, nested KVM, USB storage/net, s2idle and hibernate
  resume, ...) over three boots: boot 1 runs eight checks and hibernates, boot 2
  resumes, boot 3 suspends to s2idle (the runner wakes it through a QEMU monitor
  fifo after `VM_A_WAKE_DELAY` seconds if the RTC alarm does not); level B boots a Guix System with the kernel and runs Docker from
  a local image. Needs `/dev/kvm` and a built kernel:
  `VM_KERNEL_OUT=$(guix build -L "$PWD/channel" linux-thinkpad-p14s-gen1-amd) guix shell -m manifest.scm -- bats -r tests/vm --filter-tags vm,level-a`
  (or `vm,level-b`). Without `VM_KERNEL_OUT` (directory with `bzImage`) or KVM
  the tests skip; `VM_TESTS_REQUIRED=1` makes that a failure. Level A also reads
  `VM_A_*` overrides (`VM_A_TIMEOUT`, `VM_A_CHECK_TIMEOUT`, `VM_A_MEMORY`,
  `VM_A_SMP`, `VM_A_KVM_DEVICE`, `VM_A_WORKDIR`, `VM_A_EXTRA_APPEND`,
  `VM_A_QEMU`, `VM_A_INITRAMFS`, `VM_A_WAKE_DELAY`, `VM_A_ACCEL`); see the
  header of `scripts/vm/run-level-a.sh`. `VM_A_ACCEL` is optional, `kvm` when
  unset; `tcg` emulates the guest (no `/dev/kvm` needed by the script), any
  other value fails.

Any `guix ... -L` must use an absolute path (`-L "$PWD/channel"` from the repo
root): linux.scm's `local-file`s resolve against the load path, so a relative
`-L channel` fails with `canonicalize-path: No such file or directory`.

Do not run the S1 and S3 slow tests at the same time.

## Full verification

`scripts/verify.sh [--from STAGE] [--to STAGE]` runs the stages `unit`,
`integration`, `slow`, `build`, `post-build`, `system-build`, `vm-a`, `vm-b` in
that order (the executables are in `scripts/stages/`) and stops at the first
failure. Each run writes per-stage status and seconds to
`docs/results/verify-<UTC timestamp>.tsv`. `build` sets `VERIFY_KERNEL_OUT` to
the kernel output; starting after `build` (for example `--from post-build`)
takes it from the environment or from the already built package, and fails if
the kernel is not built. `post-build` checks the source tarball against
`keys/signatures/linux-<version>.tar.sign` and `keys/kernel-org.gpg` (offline)
and that `lib/modules/<release>` exists. `vm-a` and `vm-b` run with
`VM_TESTS_REQUIRED=1`. The build and VM stages take hours the first time.

Build parallelism: this machine's guix-daemon runs with `--cores=2`, so a build
is slow unless the client asks for more. Set `KERNEL_BUILD_CORES` (default
`nproc`) for the scripts, or pass `GUIX_BUILD_OPTIONS=--cores=N` / `--cores=N`
to `guix build` directly. `scripts/stages/build`, `scripts/update-linux.sh` and
`scripts/vm/run-level-a.sh` add `--cores=$KERNEL_BUILD_CORES` to
`GUIX_BUILD_OPTIONS` through `scripts/lib/build-cores.sh`.

## Initrd modules

The package declares its own initrd module list (property
`base-initrd-modules`, in `linux.scm`) instead of inheriting linux-libre's:
`nvme dm-crypt xhci_pci usbhid hid-generic` for the laptop boot, and
`virtio_pci virtio_blk virtio_net virtio_console 9pnet_virtio 9p cirrus-qemu`
for VMs. A default Guix `operating-system` and Guix test VMs therefore build
with this kernel. Every name is also in `keep-modules.list`.

## Updating the kernel

The daily `kernel-update.yml` is meant to take new releases by itself (not run
on GitHub yet; `docs/kernel-updates.md`). By hand or in that workflow, only with
`scripts/update-linux.sh` (`--no-build` skips the validation build, `--to
VERSION` takes that version instead of `latest_stable`, `--save-configs DIR`
keeps the old and new full configurations on a series change).
It also stores the verified `linux-<version>.tar.sign` in `keys/signatures/`,
which `post-build` uses. When a new series regenerates the defconfig it also runs
`scripts/modules-by-default.sh`; a new series without an option listed in
`builtin-options.list` stops the update, naming it. A point release converts
nothing.
Never edit `%linux-version` or `%linux-hash` in `linux.scm` by hand. The script
does not commit or push.

## Regenerating the defconfig

`scripts/regenerate-defconfig.sh (--modules <modprobed-db file> | --keep-unused) --source <kernel tree> [--base <config>]`.

Until step 2 of the change `trim-kernel-to-modules` has been reviewed, use
`--keep-unused --base channel/thinkpad-p14s-gen1-amd/packages/aux-files/p14s-gen1-amd.defconfig`.
A normal regeneration (`--modules`) now also removes drivers that used to be
built in and were never seen by modprobed-db; before running one, names such as
`rtc_cmos`, `loop`, `sd_mod`, `nls_cp437` and `button` must be in
`keep-modules.list`.

`--keep-unused` takes no module list and removes no driver. It and `--modules`
exclude each other, and one is required. With `--modules`, input is the
modprobed-db list plus `keep-modules.list`. `trim.config` holds the `=y` cuts.
Both modes run `scripts/modules-by-default.sh` on the base (before
`localmodconfig`) and again after `trim.config`, which is then merged once more.
Collection is described in `docs/modprobed-db.md`. Do not hand-edit the
defconfig.

## Modules by default

`scripts/modules-by-default.sh SOURCE_DIR` converts `SOURCE_DIR/.config` in
place: every option that can be a module becomes one, except those in
`builtin-options.list` (`NAME reason` per line, without `CONFIG_`). It fails on a
missing list, a line without a reason, or a listed option that does not end built
in. A slow test fails if the committed defconfig builds in an option that could
be a module and is not listed.

## Branches and merging

Integration branch: master
Production branch: master

Topic branches (`feat/*`, `fix/*`, ...) merge straight into `master`, which is
also the branch users `guix pull`. The only automatic push is the `advance` job
of `kernel-update.yml`, for kernel updates. Merge locally (fast-forward, or
`git merge -S`) and push yourself. Never use GitHub's merge buttons (merge
commit, squash, rebase): those commits are signed by GitHub's web-flow key,
which `.guix-authorizations` does not list, so `guix pull` of the channel
breaks. Rebase the topic branch onto `master` first, so the tested PR head is
what gets published.

## CI (GitHub Actions)

Details and maintainer settings: `docs/ci.md`.

- `ci.yml` on pull requests to `master` and pushes to `master`: job
  `authenticate` (`scripts/authenticate-channel.sh` on the PR head commit, not
  GitHub's unsigned merge ref), then `unit`, `integration` and `slow`, each
  through `scripts/verify.sh --from S --to S` with `VERIFY_RESULTS_DIR` under
  `$RUNNER_TEMP`. The TSV is an artifact, never committed. On a push, those
  three are skipped if a pull request run of `ci` already passed for the commit;
  `authenticate` always runs.
- `kernel-build.yml` on kernel-related changes (path filters) and by hand: job
  `build` (no secrets) takes the published kernel or one stored by the same pull
  request if it can, runs `scripts/verify.sh --from build --to post-build` and
  uploads the artifact `kernel`; job `confirm` (`master` only, no secrets) needs
  a second build with the same hash; job `publish` (`master` only) signs it and
  deploys it to GitHub Pages. Not a required check. See `docs/substitutes.md`.
- `ci.yml` and `kernel-build.yml` run no VM tests (only `kernel-update.yml`
  and `kernel-newest-guix.yml` do, level A emulated); run `scripts/verify.sh` locally before merging a
  change to `channel/**`, the defconfig, `keep-modules.list`, `trim.config` or
  the LLVM pin. Green CI alone is enough to merge (accepted risk).
- `kernel-update.yml` (daily and by hand, `master` only): jobs `plan`,
  `prepare`, `commit`, `test`, `build`, `confirm`, `publish`, `advance`,
  `report`. It pushes the bot's signed update to `master` only after the site
  serves that kernel, and opens an issue when it stops. The repository variable
  `KERNEL_UPDATE_PAUSED` (optional; unset means not paused), set to `true`,
  pauses it. See `docs/kernel-updates.md`.
- `kernel-newest-guix.yml` (every six hours, by hand, and after each
  `kernel-update` run on `master`): jobs `check`, `build`, `confirm`,
  `publish`. If the site lacks the kernel's store path for the newest Guix, it
  builds, checks, boots, confirms and publishes it. See `docs/ci.md`.
- `build-spike.yml` (manual only): tries the full-LTO build on a hosted runner
  and records timings; never gates anything. Numbers go to
  `docs/results/ci-build-spike.md` in a signed commit.
- `ci/channels.lock` pins Guix for every CI job, and `ci/image.lock` pins by
  digest the public Docker image that `ci/setup-guix.sh` installs that Guix
  from. Bump them together in their own commit, with its own CI run, like the
  LLVM pin: change `channels.lock`, run `ci/build-image.sh`, publish (the
  maintainer; CI has no registry credentials), update `image.lock`.
  `guix weather` must show substitutes for `clang-23`, `lld-23` and `llvm-23`
  at the new commit. See `docs/ci.md`.
- Actions are pinned to full commit SHAs; `tests/unit/workflows.bats` enforces
  that, least-privilege `permissions`, `timeout-minutes`, no
  `pull_request_target`, no secrets, and a clean `actionlint`. The exceptions
  are listed in `docs/ci.md`: `actions: read` for the lookups of earlier runs;
  the substitute key, `pages: write` and `id-token: write` in the `publish`
  jobs of the three publishing workflows; `workflow_run` in
  `kernel-newest-guix.yml`; the bot's key in `commit`, `contents: write` in `advance` and `issues`
  access in `plan` and `report` of `kernel-update.yml`.
- CI tests: `tests/unit/workflows.bats`, `ci-setup.bats`,
  `build-image.bats`,
  `authenticate-channel.bats`, `verify-ci.bats`,
  `commit-already-tested.bats`, `workflows-lookup.bats`, `workflows-skip.bats`
  (fixtures under `tests/fixtures/`).
- Update tests: `tests/unit/pick-kernel-update.bats`,
  `prepare-kernel-update.bats`, `update-linux-to.bats`,
  `compare-kernel-options.bats`, `check-kernel-update.bats`,
  `commit-kernel-update.bats`, `advance-channel.bats`,
  `report-kernel-update.bats`, `wait-for-artifact.bats`, `vm-a-accel.bats`,
  `workflows-update.bats`, `workflows-replaced.bats`,
  `tests/integration/bot-key-authentication.bats` and
  `kernel-option-losses.bats` (slow).
- Substitute tests: `tests/unit/export-kernel.bats`,
  `make-substitute-site.bats`, `reuse-kernel.bats`, `confirm-kernel.bats`,
  `confirmed-hash.bats`, `site-index.bats`, `site-index-hook.bats`,
  `workflows-reuse.bats`, `workflows-confirm.bats`,
  `tests/integration/export-kernel.bats`, `reuse-kernel.bats`,
  `confirm-kernel.bats` (daemon), `substitute-site.bats` (throwaway keys, HTTP
  server on 127.0.0.1).
- Newest-Guix tests: `tests/unit/newest-guix.bats`,
  `substitute-site-guix.bats`, `workflows-newest-guix.bats`.

## Conventions

- English only: code, comments, docs, commit messages.
- Commits are GPG-signed (`commit.gpgsign` is set in this repository) with
  conventional prefixes: `feat:`, `fix:`, `chore:`, `docs:`, `test:`.
- `.guix-authorizations` lists the allowed signing keys (the maintainer's and,
  once set up, the update bot's); an unsigned or unauthorized commit breaks
  `guix pull` for the channel.
- Pushing and publishing are the user's call. Do not push. The kernel update
  workflow is the one exception the user asked for. `kernel-newest-guix.yml`
  also publishes kernels by itself, but pushes nothing.
