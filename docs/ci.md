# CI

GitHub Actions for this repository. Spec and design:
`openspec/changes/add-github-ci/`, and `openspec/changes/build-kernel-in-ci/`
for the kernel build.

## Workflows

All in `.github/workflows/`. Every one has `permissions: contents: read`
(the watch job adds `issues: write`, the kernel publish job adds
`pages: write` and `id-token: write`, and the jobs that look up earlier runs,
`authenticate` in `ci.yml` and `confirm` in `kernel-build.yml`, may add
`actions: read`), actions pinned to full commit SHAs, a
`timeout-minutes` on every job, no `pull_request_target` and no secrets, except
the substitute signing key in the kernel publish job.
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
  with its output instead of running into the 60-minute job timeout.
  A PR whose commits are not signed by a key in `.guix-authorizations` fails
  `authenticate`, including any PR from a fork; the maintainer re-signs such
  commits before merging.
- `kernel-watch.yml`: daily, and by hand (`workflow_dispatch`). Runs
  `scripts/kernel-watch.sh`, which opens an issue `linux <x.y.z> available`
  (newer release of the packaged series) or `linux series <x.y> available`
  (newer series). An issue with the same title, open or closed, suppresses a
  new one, so close an issue to skip that release. It does not run
  `update-linux.sh`; update the kernel locally with that script.
- `kernel-build.yml`: builds the kernel, and publishes it from `master`. See
  "Kernel build".
- `build-spike.yml`: manual only. See "Build spike".

The `authenticate` check is an early warning, not a security boundary. On a
pull request the workflow, `scripts/authenticate-channel.sh` and the README
introduction it reads all come from the PR itself, so a PR can change the
introduction or remove the step and still pass. What protects users is
`guix pull` authenticating against the introduction they configured, plus the
maintainer reviewing and merging locally with signed commits. Reading the
introduction from `master` would not help, because the PR can also edit
`ci.yml`.

The VM tests are not in CI. They stay on the laptop: levels A and B need AMD CPU
flags (`sse4a`, `clzero`) that the measured Intel runner does not have. Run
`scripts/verify.sh` locally for those.

Accepted risk: green CI is enough to merge. A change to `channel/**`, the
defconfig, `keep-modules.list`, `trim.config` or the LLVM pin can reach
`master` without having been booted, and without having been built if nobody
looks at `kernel-build`, which is not required. A change to only
`keep-modules.list`, `trim.config` or `manifest-kernel.scm` does not start it:
the package does not read them. Checking it, and running
`scripts/verify.sh` before merging such a change, is the maintainer's call.

## Kernel build

`kernel-build.yml` runs on pull requests to `master` and pushes to `master` that
change the package, the kernel.org keys and signatures, the Guix pin, the build,
export and site scripts or the workflow itself (path filters), and by hand
(`workflow_dispatch`). The timeouts are 90 minutes for `build` and 30 for
`publish`. A new push to a pull request cancels its older run. On `master` a
running job is not cancelled, but GitHub keeps only one `publish` job waiting: if
a third arrives, the waiting one is dropped and its kernel is not published. A
manual run on `master` publishes the current one. A run of the build spike (2026-12-25, GCC,
7.3.6) built the kernel in 21 min 56 s. Times of this workflow:
`docs/results/ci-kernel-build.md`.

- `build`: read-only token, no secrets. It runs
  `scripts/verify.sh --from build --to post-build`, then
  `scripts/export-kernel.sh`, and uploads the artifact `kernel`
  (`kernel.nar.zst` and `kernel.json`), kept for 14 days, only if all of that
  passed. The stage results are the artifact `verify-kernel-build`, uploaded
  even on failure.
- `publish`: only on `master`, after `build`. It authenticates the commit,
  checks and signs the artifact with `scripts/make-substitute-site.sh` and
  deploys the site to GitHub Pages. It uses the environment `substitutes` and
  its secret `SUBSTITUTE_SIGNING_KEY`, and runs one at a time.

It is not a required check. With path filters, GitHub would leave a required
check pending on a pull request that does not start the workflow. Look at it
before merging a kernel change.

Setup, trust, key rotation and use on the laptop: `docs/substitutes.md`.
First publication: `docs/results/first-substitute.md`.

## How CI pins Guix

Each job runs `ci/setup-guix.sh`, which installs Guix from a prebuilt public
Docker image instead of running the installer and `guix pull` on the runner.

- `ci/channels.lock`: the `guix` channel at a fixed commit, with its
  introduction. It lives outside `channel/` because `guix pull` of this channel
  compiles every `.scm` there.
- `ci/image.lock`: one line, `docker.io/<name>@sha256:<digest>`
  (`docker.io/horellanaf/guix-ci`).

The script pulls the image (at most 3 attempts of 300 s each, with a delay
before each retry), extracts `gnu`, `var/guix` and `guix-ci` onto the runner,
creates the build users and starts `guix-daemon` with normal build isolation
(no privileged container). It links `~/.config/guix/current`, puts the image's
complete `guix.git` checkout in `~/.cache/guix/checkouts-v2` with a current
modification time (Guix deletes checkouts older than 90 days, and the image's
have a fixed 1970 date), and fails if the
image's Guix commit differs from `ci/channels.lock`. Only then does it put the
image's Guix first on `PATH`.

It also appends `SSL_CERT_DIR`, `SSL_CERT_FILE` and `GIT_SSL_CAINFO`, pointing
at the runner's CA certificates, to `$GITHUB_ENV`, so Guix's git can verify TLS
certificates in later steps. The `unit` stage's `guix shell --pure` drops the
three variables; the `integration` stage keeps them. The script stops before
pulling if `GITHUB_PATH` or `GITHUB_ENV` is unset, or the CA bundle or the image
lock is unusable.

All of these variables are optional:

| Variable | Default when unset | Use |
|---|---|---|
| `CI_GUIX_IMAGE_LOCK` | `ci/image.lock` | image reference file |
| `CI_GUIX_ROOT` | `/` | prefix for what is extracted and the daemon socket (tests) |
| `CI_GUIX_PULL_TIMEOUT` | `300` | seconds per `docker pull` attempt |
| `CI_GUIX_CERT_DIR` | `/etc/ssl/certs` | directory holding `ca-certificates.crt` |

### Why an image

Installing and pulling in each job depended on servers that failed in CI:

- Without the CA variables Guix's git reported "certificate signer not
  trusted". With them, run 51618819763 got HTTP 504 from `git.guix.gnu.org`
  and cut transfers from `codeberg.org`, also with Ubuntu's git.
- In run 51511054747 `guix pull` itself failed, once after about 40 minutes
  waiting on Software Heritage.
- In run 51621131794 `ftp.gnu.org` was unreachable once.

In run 51663842354 (throwaway branch, the image built by `ci/build-image.sh`)
`ci/setup-guix.sh` took 57 to 95 s instead of 12 to 18 minutes, and `unit`, `integration` and
`slow` passed. `integration` ran with git's network blocked, so its
`guix time-machine` test used the image's checkout and not a clone.

### Building and publishing the image

`ci/build-image.sh OUTDIR` pulls Guix from `ci/channels.lock`, adds the tools of
`manifest.scm` and `manifest-kernel.scm` and a `guix.git` checkout, and leaves
an OCI layout in `OUTDIR`. It needs `skopeo`, which is not in `manifest.scm`,
and about 10 GB of scratch space under `TMPDIR`:
`TMPDIR=<dir on disk> guix shell -m manifest.scm skopeo -- ci/build-image.sh OUTDIR`.
It never publishes: it prints the publish command and the digest, and the
maintainer runs the command after `skopeo login docker.io`, so CI has no registry
credentials. The published tag names the Guix commit and the image digest, so a
rebuild does not move an older image's tag.
`CI_IMAGE_NAME` (optional) replaces the default name
`docker.io/horellanaf/guix-ci`. (`guix pack ... guix` is not used: that package
is an older snapshot, 3190 commits behind the pin.)

Keep the OCI layout: if Docker Hub loses the image, CI stops.

### Trust and review

The pull from `ci/channels.lock` is authenticated when the image is built. CI
then trusts the digest, which fixes which bytes run, not that they are honest.
To review an image:

- run `git fsck` on its checkout and check that `HEAD` is the pinned commit;
- run `guix pull` locally from the same lock and compare `guix hash -S nar` of
  the store items;
- list its layers.

A rebuild may give a different digest.

### Bumping a pin

Each bump is its own commit, signed, with its own CI run.

- Guix: change `ci/channels.lock`, build the image, publish it, and update
  `ci/image.lock` in the same commit. `guix weather` for the new commit must
  show substitutes for `clang-23`, `lld-23` and `llvm-23`; otherwise the `slow`
  job builds LLVM and hits its timeout. Put the `guix weather` output in the
  commit message. Like the LLVM pin, it is not changed by `update-linux.sh`.
- A change to the manifests alone needs no new image; CI only downloads more
  until the next one.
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
  on `master`. Do not require the `kernel-build` jobs (see "Kernel build").
- For the kernel substitutes, set up Pages and the `substitutes` environment
  (see `docs/substitutes.md`).
- Do not rely on "Require signed commits": GitHub's web-flow signature
  satisfies it and still breaks `guix pull`.
