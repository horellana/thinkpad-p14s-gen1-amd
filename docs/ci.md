# CI

GitHub Actions for this repository. Spec and design:
`openspec/changes/add-github-ci/`, and `openspec/changes/build-kernel-in-ci/`
for the kernel build, and `openspec/changes/publish-kernels-for-current-guix/`
for the newest Guix.

## Workflows

All in `.github/workflows/`. Every one has `permissions: contents: read`,
actions pinned to full commit SHAs, a `timeout-minutes` on every job, no
`pull_request_target` and no secrets. The only exceptions:

- the kernel publish jobs (`publish` in `kernel-build.yml`, `kernel-update.yml`
  and `kernel-newest-guix.yml`): `pages: write`, `id-token: write`, the environment
  `substitutes` and its secret `SUBSTITUTE_SIGNING_KEY`;
- jobs that look up earlier runs (`authenticate` in `ci.yml`, `confirm`):
  `actions: read`;
- in `kernel-update.yml`: `plan` has `issues: read`, `report` `issues: write`,
  `advance` `contents: write` (the only job that pushes), and `commit` has the
  environment `channel-updates` and its secret `KERNEL_UPDATE_SIGNING_KEY`.

Only `kernel-newest-guix.yml` may start on `workflow_run`, and only when
`kernel-update` completes on `master`.

`tests/unit/workflows.bats` enforces these rules and runs `actionlint`.

- `ci.yml`: on pull requests to `master` and pushes to `master`. Jobs:
  `authenticate` first (`scripts/authenticate-channel.sh` on the PR head
  commit, with a local `keyring` branch; not GitHub's unsigned merge ref), then
  `unit`, `integration` and `slow`, each needing `authenticate` and skipped on
  `master` if the commit already passed them (see "Tests on master"). Each runs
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
- `kernel-update.yml`: daily, and by hand (`workflow_dispatch`), on `master`.
  Takes a new kernel.org release: prepares, signs, tests, builds, publishes and
  only then pushes to `master`; opens an issue if it stops. The repository
  variable `KERNEL_UPDATE_PAUSED`, set to `true`, pauses it. See
  `docs/kernel-updates.md`.
- `kernel-build.yml`: builds or downloads the kernel and checks it, and
  publishes it from `master`. See "Kernel build".
- `kernel-newest-guix.yml`: every six hours, by hand, and when a `kernel-update`
  run on `master` ends. Publishes the kernel for the newest Guix if the site
  lacks it. See "The newest Guix".
- `build-spike.yml`: manual only. See "Build spike".

### Tests on master

Merges are fast-forward, so the commit that reaches `master` is usually the one
its pull request tested. On a push, the last step of `authenticate`
(`scripts/commit-already-tested.sh`) asks GitHub for a successful `ci.yml` run
of a pull request for that exact commit. If there is one, `unit`, `integration`
and `slow` are skipped and GitHub shows them as skipped. The step's log gives
the reason.

`authenticate` always runs. Pull requests skip nothing. Any doubt runs the
tests: a direct push, a run that failed, was cancelled or is still running, an
error or timeout of the request, or an unexpected answer. The lookup never fails
the job. Accepted: the tests do not notice on `master` what changed outside the
commit since the pull request, such as the runner image.

No input or setting turns the skipping off. To run the tests of a commit again,
re-run its pull request's `ci` run, or run
`scripts/verify.sh --from unit --to slow` locally. To run them in the run on
`master`, delete the successful pull request runs of `ci` for that commit
(`gh run delete RUN-ID`), then re-run all jobs of the `master` run.

The `authenticate` check is an early warning, not a security boundary. On a
pull request the workflow, `scripts/authenticate-channel.sh` and the README
introduction it reads all come from the PR itself, so a PR can change the
introduction or remove the step and still pass. What protects users is
`guix pull` authenticating against the introduction they configured, plus the
maintainer reviewing and merging locally with signed commits. Reading the
introduction from `master` would not help, because the PR can also edit
`ci.yml`.

`ci.yml` and `kernel-build.yml` run no VM tests. Levels A and B under KVM stay
on the laptop: they need AMD CPU flags (`sse4a`, `clzero`) that the measured
Intel runner does not have. Run `scripts/verify.sh` locally for those. Only
`kernel-update.yml` and `kernel-newest-guix.yml` boot a kernel in CI: level A,
emulated (`VM_A_ACCEL=tcg`), in their `build` jobs. It takes about two and
a half minutes on a runner (`docs/results/emulated-boot.md`).

Accepted risk: green CI is enough to merge. A change to `channel/**`, the
defconfig, `keep-modules.list`, `trim.config` or the LLVM pin can reach
`master` without having been booted, and without having been built if nobody
looks at `kernel-build`, which is not required. A change to only
`keep-modules.list`, `builtin-options.list`, `trim.config` or
`manifest-kernel.scm` does not start it:
the package does not read them. Checking it, and running
`scripts/verify.sh` before merging such a change, is the maintainer's call.

## Kernel build

`kernel-build.yml` runs on pull requests to `master` and pushes to `master`
that change the package, the kernel.org keys and signatures, the Guix pin, the
build, reuse, export, confirm, site and artifact wait scripts or the workflow
itself (path filters), and by hand (`workflow_dispatch`). The timeouts are 90 minutes for
`build` and `confirm` and 30 for `publish`. A new push to a pull request
cancels its older run. On `master` a running job is not cancelled, but GitHub
keeps only one `publish` job waiting: if a third arrives, the waiting one is
dropped and its kernel is not published. A manual run on `master` publishes the
current one. A run of the build spike (2026-12-25, GCC, 7.3.6) built the kernel
in 21 min 56 s. Times of this workflow: `docs/results/ci-kernel-build.md`.

- `build`: read-only token, no secrets. It first tries to get the kernel
  already built (see "Where the kernel comes from"), then runs
  `scripts/verify.sh --from build --to post-build`, which compiles only what it
  did not get, then `scripts/export-kernel.sh`, and uploads the artifact `kernel`
  (`kernel.nar.zst` and `kernel.json`), kept for 14 days, only if all of that
  passed. The stage results are the artifact `verify-kernel-build`, uploaded
  even on failure.
- `confirm`: only on `master`, after `build`. No secrets and no environment. It
  looks for a second build with the same hash (see "The second build").
- `publish`: only on `master`, after `build` and `confirm`. It authenticates the
  commit, checks and signs the artifact with `scripts/make-substitute-site.sh`,
  which signs only the hash that `confirm` passed on, and deploys the site to
  GitHub Pages. It uses the environment `substitutes` and its secret
  `SUBSTITUTE_SIGNING_KEY`, and runs one at a time.

The three workflows that publish (`kernel-build.yml`, `kernel-update.yml` and
`kernel-newest-guix.yml`) run
`scripts/wait-for-artifact.sh github-pages` between the upload and the
deployment, which waits until GitHub lists the uploaded site and fails after
about two minutes. A deployment failed on 2026-12-25 without this wait.

It is not a required check. With path filters, GitHub would leave a required
check pending on a pull request that does not start the workflow. Look at it
before merging a kernel change.

Setup, trust, key rotation and use on the laptop: `docs/substitutes.md`.
First publication: `docs/results/first-substitute.md`. Downloading a
published kernel took the `build` job to about 2 minutes on GitHub. The `confirm`
job, with a kernel that the site already had, and skipping tests on `master`
have worked on GitHub too. Reusing a stored kernel, and `confirm` with a new
kernel, have been tested only locally.

### Where the kernel comes from

A store path names one build, so `build` can ask for this commit's path before
it compiles (`scripts/reuse-kernel.sh`):

1. Downloaded from the site. Every run authorizes `keys/substitutes.pub` on its
   runner and asks the site for that one path. Nothing else in CI trusts this
   key.
2. Reused from an earlier run of the same pull request. A pull request run
   stores its kernel with `actions/cache` once it passed the checks and was
   exported, under the key `kernel-v1-<store hash>`. A later run of that pull
   request checks it before using it.
3. Compiled, if neither gave it. A missing, damaged or unreachable copy leads
   here, not to a failed run.

`post-build` runs in all three cases. The run's summary says which one it was:
``Kernel `<store path>`: compiled``, `downloaded from the site` or
`reused from an earlier run`. A failed run has the line too, once the store path
is known. If the kernel was to be compiled and the job failed, it says
`the build failed` instead of `compiled`. A cancelled run has no line.

A run on `master` never restores or stores a cached kernel, so nothing that a
pull request can write gets signed. A kernel that is not on the site yet is
therefore compiled from scratch on `master`, even if its pull request built it.
That is also the second, separate build that `confirm` compares with the pull
request's.

To force a compilation:

- Not published yet, on a pull request: delete the stored kernel
  (`gh cache delete kernel-v1-<store hash>`, the hash is in the store path),
  then re-run the run. Do this too if a stored kernel cannot be used: the runs
  compile but do not replace it.
- Already published: `kernel-build` downloads it, and no input changes that.
  Start `build-spike` by hand, which does not use the site and publishes nothing
  (see "Build spike").

### The second build

`scripts/confirm-kernel.sh` takes the store path and content hash of the `build`
job's kernel and asks, in this order:

1. the live site: does it offer this path, signed by `keys/substitutes.pub`?
2. the artifacts of successful pull request runs of `kernel-build.yml` for this
   exact commit;
3. its own compilation, with only the official substitute servers.

The first source that has the same path settles it. In the usual case that is
the pull request's build, so `master` compiles once. A source that is missing,
expired or fails leads to the next one. A kernel that the site already offers
with this hash needs no further build.

The pull request's runs settle it only if every listed one was read and agreed.
If one cannot be read (failed or timed out download, expired artifact, unusable
description, another store path) or more than five are listed, the log says why
and `confirm` compiles. A different hash in any of the first five that can be
read still fails the run.

If a source has another hash, the run fails at once and asks no further source.
Nothing is signed, the site does not change, and the log of `confirm` shows both
hashes. No input publishes such a kernel. Meanwhile the laptop compiles it.

What to do then:

- Do not re-run until it passes. Another build may happen to agree and hide the
  difference.
- Keep both kernels before they expire, after 14 days:
  `gh run download RUN-ID -n kernel -D DIR`, for the failed run and for the run
  that its log names. If it names the site, take the site's narinfo and archive.
  If it says "this build", the log has only that build's hash.
- Build the same commit on a machine of your own that does not have this kernel
  in its store, with the Guix of `ci/channels.lock`, and compare the hash of the
  result with both:

  ```sh
  path=$(guix time-machine -C ci/channels.lock -- build \
    --substitute-urls="https://bordeaux.guix.gnu.org https://ci.guix.gnu.org" \
    -L "$PWD/channel" linux-thinkpad-p14s-gen1-amd)
  guix hash -S nar "$path"
  ```

- Find out why they differ. Until it is explained, treat it as possible
  tampering.

## The newest Guix

The pinned Guix and the laptop's Guix can give the kernel different store paths.
`kernel-newest-guix.yml` covers a laptop that just ran `guix pull`; what that
means for the laptop, and the accepted risk, are in "The newest Guix" in
`docs/substitutes.md`. The pin in `ci/channels.lock` stays the one the tests use
and is raised by hand.

- `check`: `scripts/check-newest-guix.sh` asks once, with
  `scripts/newest-guix.sh`, for the newest commit of the channel in `ci/channels.lock`; every later job uses that commit, through
  `guix time-machine`, which authenticates it. The job computes the kernel's
  store path and asks the site for its narinfo. If the site offers it, the run
  ends green. If the answer is neither that narinfo nor "not found", the run
  fails and nothing is built.
- `build`: builds the kernel with that Guix, runs the `post-build` checks and
  the emulated level A boot, and exports it.
- `confirm`: needs a second build with the same store path and hash (see "The
  second build"). If it compiles, it does so with the same Guix as `build`.
- `publish`: authenticates the channel, then signs and deploys.

`build`, `confirm` and `publish` are skipped when there is nothing to do. The
workflow opens no issues and changes nothing in the repository.
`KERNEL_UPDATE_PAUSED` does not pause it.

`scripts/newest-guix.sh OUT_DIR [COMMIT]` writes the commit, a copy of the lock
that names it and a `guix` wrapper to `OUT_DIR`. The CI image's checkout of Guix
is a partial clone, which `guix time-machine` cannot complete by itself, so the
script first fetches the commit into it with Git (`docs/results/newest-guix.md`).
It looks under `$XDG_CACHE_HOME/guix/checkouts-v2`, by default
`~/.cache/guix/checkouts-v2`, and changes only a partial clone of the lock's
URL. `NEWEST_GUIX_LOCK` (optional) names another lock file; unset, it is
`ci/channels.lock`.

Its `check` and `build` jobs ran on GitHub from a throwaway branch
(`docs/results/newest-guix.md`); `confirm` and `publish` have not run yet.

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
  on `master`. Do not require the `kernel-build` jobs (see "Kernel build"). Such
  a rule must not apply to the token of `kernel-update.yml`: the commit that
  `advance` pushes has no `ci` run. This has not been tried.
- For the automatic updates, set up the environment `channel-updates`, the bot's
  key and `KERNEL_UPDATE_PAUSED` (see `docs/kernel-updates.md`).
- For the kernel substitutes, set up Pages and the `substitutes` environment
  (see `docs/substitutes.md`).
- Do not rely on "Require signed commits": GitHub's web-flow signature
  satisfies it and still breaks `guix pull`.
