# Design

## Context

See proposal.md (Why). Facts the design relies on, checked on 2026-12-07:

- GitHub documentation: a standard `ubuntu-latest` runner for a public
  repository has 4 vCPU, 16 GB RAM and 14 GB SSD; jobs on hosted runners stop
  after 6 hours. The CPU model is not documented. KVM is mentioned only as
  "hardware acceleration for Android". Pull requests from forks get no secrets
  and a read-only `GITHUB_TOKEN`. GitHub advises against self-hosted runners on
  public repositories and recommends pinning actions to a full commit SHA.
- Installing Guix and running `guix pull` in each job depended on servers that
  failed in CI: `guix pull` itself in run 51511054747 (once after about 40
  minutes waiting on Software Heritage), HTTP 504 from `git.guix.gnu.org` and
  transfers cut by `codeberg.org` in run 51618819763, and `ftp.gnu.org`
  unreachable in run 51621131794.
- Every stage in `scripts/stages/` calls `guix` (or `guix shell`) from `PATH`.
  `scripts/verify.sh` honours `VERIFY_RESULTS_DIR`.
- `tests/integration/channel-auth.bats` clones the repository, creates the
  `keyring` branch from `origin/keyring` in that clone, and authenticates up to
  `HEAD` with the introduction published in `README.md`. In the clone,
  `origin/keyring` means the `keyring` branch of the checkout, so the checkout
  needs a local `keyring` branch.
- `scripts/update-linux.sh` reads `latest_stable` from
  `https://www.kernel.org/releases.json`; `linux.scm` defines
  `%linux-version` exactly once (enforced by `tests/unit/lint.bats`).

## Goals / Non-Goals

**Goals:**
- The CI result depends only on the commit under test, `ci/channels.lock` and
  the image named in `ci/image.lock`, not on the day it runs.
- Workflows and the release-watch logic are testable with bats, offline, like
  the rest of the repository.

**Non-Goals:**
- Caching `/gnu/store` between runs with `actions/cache` (D2). Substitutes from
  ci.guix and bordeaux cover what the image lacks.
- Making the CI wait for or check a local `verify.sh` run (accepted risk in
  the proposal).

## Decisions

### D1. Pinned Guix: one profile first on `PATH`, not `time-machine`

The stages call `guix shell` themselves, so wrapping `verify.sh` in
`guix time-machine -- ...` would pin only the outer command. Putting the profile
of the pinned Guix first on `PATH` pins every `guix` the stages run without
editing them. Alternative rejected: editing every stage to go through
`time-machine` (couples the local workflow to CI).

`ci/channels.lock` is a channels file with only the `guix` channel at a fixed
commit, plus its introduction. It is outside `channel/` because `guix pull` of
this channel compiles every `.scm` there.

### D2. Guix comes from a prebuilt image pinned by digest

`ci/build-image.sh OUTDIR`, run by the maintainer, does an authenticated
`guix pull` from `ci/channels.lock`, packs that profile and the tools of
`manifest.scm` and `manifest-kernel.scm` (`guix pack -f docker`), and adds a
complete `guix.git` checkout at the pin as a second layer. It leaves an OCI
layout and prints the publish command and digest; it never publishes, so CI has
no registry credentials. `ci/image.lock` holds
`docker.io/horellanaf/guix-ci@sha256:<digest>`.

`ci/setup-guix.sh` pulls that reference (3 attempts, 300 s each), extracts only
`gnu`, `var/guix` and `guix-ci`, creates the build users, starts `guix-daemon`
with normal isolation (no privileged container), links `~/.config/guix/current`,
puts the checkout in `~/.cache/guix/checkouts-v2` and fails if the image's Guix
commit differs from `ci/channels.lock`.

It also appends `SSL_CERT_DIR`, `SSL_CERT_FILE` and `GIT_SSL_CAINFO`, pointing
at the runner's `/etc/ssl/certs`, to `$GITHUB_ENV`; TLS verification stays on.
These variables are necessary for Guix's git but were not sufficient on their
own (run 51618819763).

Trust: the pull is authenticated when the image is built. CI then trusts the
digest, which says which bytes run, not that they are honest; `docs/ci.md`
lists how to review an image. Rebuilds may give different digests.

In run 51663842354 (throwaway branch, the image built by `ci/build-image.sh`)
the setup took 57 to 95 s instead of 12 to 18 minutes and `unit`, `integration` (with git's network
blocked) and `slow` passed; `slow` now also runs 3 tests that used to skip
because `~/.config/guix/current` was missing. Run 51661891321 had failed before
the script refreshed the checkout's modification time: Guix deletes cached
checkouts older than 90 days and the image layer has a 1970 date.

Alternatives rejected:
- the installer plus `guix pull` in every job (the earlier design): depends on
  the failing servers;
- a personal GitHub mirror of `guix.git`: worked in run 51621131794, attempt 2,
  but depends on a third party;
- an own fork: still 14 minutes per job;
- `actions/cache`: cold runs still depend on the failing server;
- the CA variables alone: not sufficient;
- `guix pack ... guix`: that package is an older snapshot, 3190 commits behind
  the pin.

### D3. One workflow per purpose, stages reused as they are

- `.github/workflows/ci.yml` on `pull_request` (base `master`) and `push`
  (`master`). Jobs: `authenticate` first; then `unit`, `integration`, `slow`,
  each needing `authenticate`. Each job runs the matching stage with
  `scripts/verify.sh --from <stage> --to <stage>` and
  `VERIFY_RESULTS_DIR=$RUNNER_TEMP/results`, and uploads that directory as an
  artifact. Separate jobs show which stage failed and run `unit` and
  `integration` in parallel. Each job repeats the setup, which is a few
  minutes per job, and that is accepted.
- `.github/workflows/kernel-watch.yml` on `schedule` (daily) and
  `workflow_dispatch`.
- `.github/workflows/build-spike.yml` on `workflow_dispatch` only.

### D4. Authentication checks the commit that would be published

`actions/checkout` checks out the PR head commit, not GitHub's synthetic
merge commit (`refs/pull/N/merge`), which is unsigned and would always fail.
It uses `fetch-depth: 0` and creates the local `keyring` branch.
`scripts/authenticate-channel.sh` reads the introduction commit and
fingerprint from `README.md`, the same snippet users copy, and runs
`guix git authenticate` up to `HEAD`. CI calls it directly. The existing
`channel-auth.bats` keeps testing authentication behavior; the extraction of
the introduction moves into the script, and the test calls it, so the parsing
exists once. Consequence: a PR whose commits are not signed by an authorized
key fails, including any PR from a fork. Such commits must be re-signed by
the maintainer before merging, so this failure is intended.

### D5. Release watch: decision in a script, effect in the workflow

`scripts/kernel-watch.sh` reads `releases.json` (URL overridable, as in
`update-linux.sh`) and `%linux-version` from `linux.scm`, and prints at most
two lines. `stable <x.y.z>` means a newer release of the packaged `x.y`
series exists. `series <x.y>` means a stable series newer than the packaged
one exists. It calls `gh` to create an issue per line, unless an issue (open or
closed) with exactly the same title already exists; a closed issue means the
maintainer chose to skip it. The script lists issues with `--state all` and a
limit high enough not to miss a match, and compares titles itself (titles:
`linux <x.y.z> available`, `linux series <x.y> available`). The `gh` CLI is
preinstalled on the runner; tests use a stub `gh` on `PATH` and a fixture
`releases.json`. The job has `issues: write`, every other job and workflow
`contents: read`. If the packaged series is end-of-life or missing from
`releases.json`, the `series` issue body says so. The watch job does not need
Guix: it runs `bash`, `jq` and `gh`, which the runner image provides. This
departs from "tools come from `manifest.scm`" to save the Guix setup on a
daily job. The tests still run under `manifest.scm` with the stubbed `gh`.

### D6. Workflow hardening, enforced by unit tests

A unit test (`tests/unit/workflows.bats`) fails when any workflow:
- lacks a top-level `permissions:` block, or grants more than
  `contents: read`, except `issues: write` on the watch job;
- uses an action that is not pinned to a 40-hex commit SHA;
- has a job without `timeout-minutes`;
- uses `pull_request_target` or references `secrets.` other than
  `GITHUB_TOKEN`;
- does not pass `actionlint`.

`actionlint` and `yq` (mikefarah) come from `manifest.scm` (Guix has
`actionlint` 1.7.7 and `yq` 4.53.3); the structural rules read the YAML with
`yq` instead of text matching, so workflow formatting stays free. Timeouts:
`authenticate` 30, `unit` 45, `integration` 60, `slow` 90, `kernel-watch` 10,
`build-spike` 350 minutes (under the 6-hour hosted limit, so the job reports
instead of being killed). These are starting values; the first runs adjust
them. `concurrency` cancels superseded runs of the same PR.

### D7. Build spike records, never gates

`build-spike.yml` installs Guix as in D2, records `nproc`,
`/proc/cpuinfo` model name and flags, `free -b`, `df` and whether `/dev/kvm`
exists and opens. It then runs `scripts/verify.sh --from build --to
post-build` under `/usr/bin/time -v`, plus `df` again, and uploads all of it
as an artifact. The build step has its own `timeout-minutes` (330), below
the job's 350, so the `if: always()` upload still runs when the build runs
out of time. It never fails the repository's status: a timeout or out of
memory is itself the measurement. The maintainer writes the numbers to
`docs/results/ci-build-spike.md` in a signed commit. It runs only after the
LLVM 23 / full-LTO change is on `master`.

### D8. Branches and merging

`CLAUDE.md` declares `Integration branch: master` and
`Production branch: master`. Merges are local (fast-forward, or `git merge -S`)
and pushed by the maintainer. The repository settings (maintainer action,
documented, not automated) disable the merge buttons, require approval for
first-time contributors' workflows, and require the `ci` checks on `master`.
"Require signed commits" is not used: GitHub's web-flow signature satisfies
it and still breaks `guix pull`.

## Risks / Trade-offs

- [The pinned Guix commit has no substitutes for `clang-23`/`llvm-23`, so
  `slow` builds LLVM] → the pin is accepted only after `guix weather` shows
  them; the `slow` timeout stops a run that is compiling LLVM instead of
  hanging for 6 hours.
- [Guix setup is repeated in every job] → accepted for isolation and
  simplicity.
- [14 GB disk is too small for `slow` (store + kernel source + LLVM 23)] → the
  first CI run records `df`; if it fails, free runner space (remove preinstalled
  SDKs) in the setup script, as a measured follow-up.
- [Docker Hub loses the image or is unreachable] → bounded retries, then the job
  fails; without the image CI stops, so the maintainer keeps the OCI layout.
- [A published image is not what the pins describe] → the digest only fixes the
  bytes; the setup checks the Guix commit, and the maintainer can review the
  image (`docs/ci.md`).
- [`ci/channels.lock` drifts behind what users `guix pull`] → bump it with a new
  image in its own commit with a full CI run, like the LLVM pin; the watch job
  does not cover this.
- [kernel.org `releases.json` changes format] → the watch script fails with a
  clear error and the scheduled run is red; no issue is opened by mistake.
- [The PR head is tested, not the merge with `master`] → topic branches are
  rebased onto `master` and merged by fast-forward, so the head is what gets
  published.
- [The `authenticate` check runs code from the PR itself: the workflow,
  `scripts/authenticate-channel.sh` and the README introduction it reads can
  all be changed by the PR, so a PR can still pass] → it is an early warning,
  not a security boundary. Users are protected by `guix pull` authenticating
  against the introduction they configured, and by the maintainer reviewing and
  merging locally with signed commits. Reading the introduction from `master`
  would not close the gap, because the PR can also edit `ci.yml`.
- [Accepted, from the proposal: green CI is enough to merge, so channel
  changes may be published without a build or VM boot.]

## Migration Plan

Additive: no existing script or stage changes behavior, apart from
`channel-auth.bats` calling the new authentication script. The maintainer
publishes the image before the commit that names its digest can pass CI.
Rollback: revert the commits; GitHub then runs nothing. The published image and
the repository settings in D8 are removed by hand.

## Open Questions

- Daily schedule time (UTC); any off-peak hour works.
