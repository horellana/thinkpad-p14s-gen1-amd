# Proposal

## Why

Every check runs only on the maintainer's laptop, so a pull request or a push
to `master` (the branch users `guix pull`) can break the test suite or the
channel's authentication without anything noticing. A new stable kernel is
noticed only when someone looks. GitHub Actions can run the cheap stages
(authentication, unit, integration, slow) on every change and watch kernel.org
at no cost for a public repository. It cannot reliably build the full-LTO
kernel or boot the VMs: the standard runner has 4 vCPU, 16 GB RAM, 14 GB SSD
and a 6-hour job limit, its CPU model is not documented, and the full-LTO build
time is not measured yet.

## What Changes

- New `ci/channels.lock` pinning the `guix` channel. Every CI job runs the
  Guix revision it names, so the `guix` that the stages call is the pinned
  one. Guix comes from a prebuilt public Docker image pinned by digest in
  `ci/image.lock`, built by the maintainer with `ci/build-image.sh`. The first pin is the Guix
  commit the maintainer already uses, accepted only if `guix weather` shows
  substitutes for `clang-23`, `lld-23` and `llvm-23`. The pin is bumped only in
  its own commit.
- New CI workflow on `pull_request` to `master` and `push` to `master`: channel
  authentication (`guix git authenticate` on the pushed or PR head commit, not
  GitHub's unsigned merge ref), then `unit`, `integration` and `slow` through
  the existing `scripts/verify.sh --from/--to` stages, without reimplementing
  them. The `verify.sh` TSV is uploaded as an artifact and never committed.
- New scheduled workflow that opens a GitHub issue when kernel.org publishes a
  new stable release of the packaged series, without duplicating an open
  issue. It never runs `update-linux.sh`, writes no code and creates no commit.
- New manually triggered spike workflow that attempts the full-LTO build on a
  standard hosted runner and records wall time, peak memory, disk use, CPU
  model and whether `/dev/kvm` is usable. Its results go to `docs/results/`
  through a normal signed commit by the maintainer.
- Workflow hardening: `permissions: contents: read` by default (`issues: write`
  only on the watch job), every action pinned to a full commit SHA, an explicit
  `timeout-minutes` on every job, no `pull_request_target`, no secrets.
- Unit tests that lint the workflows (actionlint) and enforce SHA pinning,
  least-privilege permissions and timeouts.
- Documented branch flow in `CLAUDE.md` and `README.md`: topic branches merge
  straight into `master` (integration and production branch). Merges are done
  locally (fast-forward or `git merge -S`) and pushed by the maintainer. GitHub's
  merge buttons are not used: their commits are signed by GitHub's key, which
  `.guix-authorizations` does not list, so they break `guix pull`.

Out of scope: building the kernel or booting VMs in CI, self-hosted runners,
a substitute server (`guix publish`, Cuirass), automatically prepared update
patches or commits. Each needs its own change, decided with the spike's
numbers.

Accepted risk: merging requires only green CI. A change to `channel/**`, the
defconfig, `keep-modules.list`, `trim.config` or the LLVM pin can reach
`master` without having been built or booted; running `verify.sh` locally
before merging such a change is the maintainer's call.

## Capabilities

### New Capabilities

- `continuous-integration`: which checks run on which GitHub events, with the
  pinned Guix, how they reuse the verification stages, how channel
  authentication is checked, and the security constraints on the workflows
  (permissions, pinned actions, timeouts, no secrets, no commits from CI).
- `kernel-release-watch`: detecting a new stable kernel of the packaged series
  and notifying through a single GitHub issue, without changing the
  repository.

### Modified Capabilities

None. `openspec/specs/` is empty; the related capabilities (`guix-channel`,
`kernel-update`, `kernel-verification`) exist only in unarchived changes, and
this change does not alter their requirements.

## Impact

- New: `.github/workflows/` (CI, release watch, build spike), `ci/channels.lock`,
  unit tests under `tests/unit/`, `actionlint` in `manifest.scm`.
- Changed docs: `CLAUDE.md` (declared branches, local signed merges, CI),
  `README.md`, `docs/results/` (spike measurement).
- Unchanged: `channel/` (no `.scm` or aux file is added there),
  `scripts/verify.sh` and its stages, which CI calls as they are. The
  `VERIFY_RESULTS_DIR` variable already lets CI write the TSV outside the repo.
- External: GitHub Actions on the public repository (free standard runners),
  network access to Guix substitute servers and kernel.org from CI.
- Depends on `build-p14s-kernel-with-clang-full-lto-znver2` for the LLVM 23 pin
  the spike measures; the spike runs after that change reaches `master`.
