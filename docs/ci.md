# CI

GitHub Actions for this repository. Spec and design:
`openspec/changes/add-github-ci/`.

## Workflows

All in `.github/workflows/`. Every one has `permissions: contents: read`
(the watch job adds `issues: write`), actions pinned to full commit SHAs, a
`timeout-minutes` on every job, no `pull_request_target` and no secrets.
`tests/unit/workflows.bats` enforces these rules and runs `actionlint`.

- `ci.yml`: on pull requests to `master` and pushes to `master`. Jobs:
  `authenticate` first (`scripts/authenticate-channel.sh` on the PR head
  commit, with a local `keyring` branch; not GitHub's unsigned merge ref), then
  `unit`, `integration` and `slow`, each needing `authenticate`. Each runs
  `scripts/verify.sh --from S --to S` with `VERIFY_RESULTS_DIR` under
  `$RUNNER_TEMP` and uploads the TSV as an artifact. Nothing is committed.
  `integration`, like `authenticate`, checks out with `fetch-depth: 0` and
  creates a local `keyring` branch (`git fetch origin keyring:keyring`),
  because `tests/integration/channel-auth.bats` clones the checkout and needs
  `origin/keyring` and the full history in that clone. Its stage step sets
  `BATS_TEST_TIMEOUT: 900`, so a hung integration test fails after 15 minutes
  with its output instead of running into the 60-minute job timeout. In CI run
  47994338352, "the package builds from a channel pulled over file:// with only
  the guix channel" (it runs `guix time-machine`) was killed after 780 s: Guix's
  own git failed with status 128 on
  `git clone --filter=blob:none https://git.guix.gnu.org/guix.git` (into
  `~/.cache/guix/checkouts-v2/`), and Guix then waited on the Software Heritage
  vault. The log does not show git's error text. Locally (2026-12-24, `ls-remote`
  with Guix's `git-minimal` 2.55.0, the version CI used) git fails the same way
  without CA variables ("SSL certificate verification failed: certificate signer
  not trusted") and succeeds with them, so missing CA variables are the inferred
  cause, not confirmed until a CI run passes that test. `ci/setup-guix.sh` now
  sets them (see "How CI pins Guix"). The same partial clone with the variables
  set took 70 s on the maintainer's machine (one run, 356 MB); the time on the
  hosted runner is not known.
  A PR whose commits are not signed by a key in `.guix-authorizations` fails
  `authenticate`, including any PR from a fork; the maintainer re-signs such
  commits before merging.
- `kernel-watch.yml`: daily, and by hand (`workflow_dispatch`). Runs
  `scripts/kernel-watch.sh`, which opens an issue `linux <x.y.z> available`
  (newer release of the packaged series) or `linux series <x.y> available`
  (newer series). An issue with the same title, open or closed, suppresses a
  new one, so close an issue to skip that release. It does not run
  `update-linux.sh`; update the kernel locally with that script.
- `build-spike.yml`: manual only. See "Build spike".

The `authenticate` check is an early warning, not a security boundary. On a
pull request the workflow, `scripts/authenticate-channel.sh` and the README
introduction it reads all come from the PR itself, so a PR can change the
introduction or remove the step and still pass. What protects users is
`guix pull` authenticating against the introduction they configured, plus the
maintainer reviewing and merging locally with signed commits. Reading the
introduction from `master` would not help, because the PR can also edit
`ci.yml`.

The kernel build and the VM tests are not in CI. The hosted runner has 4 vCPU,
16 GB RAM, 14 GB disk and a 6-hour job limit, and its CPU model is not
documented. Run `scripts/verify.sh` locally for those.

Accepted risk: green CI is enough to merge. A change to `channel/**`, the
defconfig, `keep-modules.list`, `trim.config` or the LLVM pin can reach
`master` without having been built or booted. Running `scripts/verify.sh`
before merging such a change is the maintainer's call.

## How CI pins Guix

Each job runs `ci/setup-guix.sh`, which installs Guix and then runs
`guix pull --channels=ci/channels.lock` into a job-local profile put first on
`PATH`, so every `guix` the stages call is the pinned one.

It also appends `SSL_CERT_DIR=/etc/ssl/certs`,
`SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt` and `GIT_SSL_CAINFO` (same
file) to `$GITHUB_ENV`, so later steps of the job can verify TLS certificates in
Guix's git. It stops before any download if `GITHUB_ENV` is unset or
`ca-certificates.crt` is missing or empty. `CI_GUIX_CERT_DIR` (optional, default
`/etc/ssl/certs`; used by tests) overrides the directory. The `unit` stage's
`guix shell --pure` drops the three variables; the `integration` stage keeps
them.

- `ci/channels.lock`: the `guix` channel at a fixed commit, with its
  introduction.
- `ci/guix-install.lock`: the release tarball name and SHA-256, the installer
  script's commit, URL and SHA-256, and the three release-key fingerprints.
- `ci/guix-release-keys.asc`: the three release public keys. The setup script
  requires a valid tarball signature by one of the pinned fingerprints.

Both locks live outside `channel/` because `guix pull` of this channel compiles
every `.scm` there.

### Bumping a pin

Each bump is its own commit, signed, with its own CI run.

- `ci/channels.lock`: choose the new Guix commit. `guix weather` for that
  commit must show substitutes for `clang-23`, `lld-23` and `llvm-23`;
  otherwise the `slow` job builds LLVM and hits its timeout. Check that
  `guix pull --channels=ci/channels.lock --profile=<tmp>` works locally, and put
  the `guix weather` output in the commit message. Like the LLVM pin, it is not
  changed by `update-linux.sh`.
- `ci/guix-install.lock` and `ci/guix-release-keys.asc`: update the tarball
  name and SHA-256 (`sha256sum` on a downloaded copy), the installer commit,
  URL and SHA-256, and the fingerprints together. The fingerprints must equal
  the ones hard-coded in the downloaded installer, and the `.asc` must hold
  exactly those keys. Run `tests/unit/ci-setup.bats`.
- Actions: replace the full SHA in the workflow with the new release's commit;
  `tests/unit/workflows.bats` rejects anything that is not a 40-hex SHA.

## Build spike

`build-spike.yml` attempts the full-LTO build (`scripts/verify.sh --from build
--to post-build`) on a standard hosted runner. It records `nproc`, the CPU
model and flags, memory, disk before and after, whether `/dev/kvm` is usable,
and `/usr/bin/time -v` of the build, and uploads them as an artifact even if
the build fails or runs out of time. It never gates anything: a timeout or an
out-of-memory is itself the result.

Run it after the LLVM 23 / full-LTO change is on `master`: Actions tab, select
"build-spike", "Run workflow" (or `gh workflow run build-spike.yml`). Download
the artifact, then write the numbers, with the date and runner image, to
`docs/results/ci-build-spike.md` in a signed commit. Use them to decide whether
a later change adds the build or VMs to CI, or a self-hosted runner.

## Maintainer GitHub settings

Set by the maintainer in the repository settings; nothing in the repository
applies them. The setting names below were not verified against GitHub's
current settings page: check each when you apply it.

- Disable the merge buttons: merge commit, squash and rebase. Their commits are
  signed by GitHub's web-flow key, which `.guix-authorizations` does not list,
  so `guix pull` of the channel breaks. Merge locally (fast-forward or
  `git merge -S`) and push.
- Require approval for workflow runs from first-time contributors.
- Require the CI checks (`authenticate`, `unit`, `integration`, `slow`) to pass
  on `master`.
- Do not rely on "Require signed commits": GitHub's web-flow signature
  satisfies it and still breaks `guix pull`.
