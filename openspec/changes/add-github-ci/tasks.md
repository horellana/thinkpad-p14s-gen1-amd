# Tasks

## 1. Pinned Guix for CI

- [x] 1.1 Add `actionlint` and `yq` to `manifest.scm` and verify `guix shell -m manifest.scm -- actionlint -version` prints 1.7.7 or newer and `yq --version` names mikefarah
- [x] 1.2 Write `ci/channels.lock` with only the `guix` channel (commit and introduction) at the Guix commit the maintainer uses; verify `guix weather` for that commit reports substitutes for `clang-23`, `lld-23` and `llvm-23`, and `guix pull --channels=ci/channels.lock --profile=<tmp>` succeeds locally; record both outputs in the commit message
- [x] 1.3 Write `ci/guix-install.lock` (tarball name and SHA-256, installer commit and SHA-256, three release-key fingerprints), `ci/vendor/guix-install.sh` (byte-identical copy of `etc/guix-install.sh` at the pinned commit) and `ci/guix-release-keys.asc` with exactly those three public keys; verify the hashes with `sha256sum`, the vendored file with `cmp` against a Guix checkout at that commit, and that the three fingerprints equal the ones hard-coded in the downloaded installer
- [x] 1.4 Write the setup script in `ci/` (D2: timed tarball and signature downloads, SHA-256 checks of the tarball and the vendored installer, `VALIDSIG` against the pinned fingerprints, installer run with `GUIX_BINARY_FILE_NAME`, `guix pull` into a profile put first on `PATH`); unit tests with stubbed downloads cover a tampered tarball, a tampered installer, a signature by an unpinned key and the success path, and shellcheck passes
- [x] 1.5 Replace the installer of 1.3 and 1.4 (files removed) with a prebuilt image: `ci/build-image.sh`, `ci/image-manifest.scm`, `ci/image.lock` and a `ci/setup-guix.sh` that installs from it (D2); unit tests CI-T100 to CI-T121 pass, and `unit`, `integration` and `slow` pass on a runner with the published image

## 2. Channel authentication script

- [x] 2.1 Write `scripts/authenticate-channel.sh` (D4) that reads the introduction from `README.md` and authenticates up to `HEAD` with the `keyring` branch; make `tests/integration/channel-auth.bats` use it for the README case; verify the integration suite passes and an unsigned-commit clone fails through the script

## 3. CI workflow and its hardening tests

- [x] 3.1 Write `tests/unit/workflows.bats` (D6): permissions, SHA-pinned actions, `timeout-minutes` on every job and at most 350, no `pull_request_target`, no secrets other than `GITHUB_TOKEN`, no push/commit/tag/merge steps, actionlint clean; verify each rule fails on a fixture workflow that breaks it
- [x] 3.2 Write `.github/workflows/ci.yml` (D3, D4): triggers, `authenticate` then `unit`, `integration`, `slow` via `verify.sh --from/--to` with `VERIFY_RESULTS_DIR` under `$RUNNER_TEMP`, results artifact, head-commit checkout with `fetch-depth: 0` and a local `keyring` branch, concurrency; verify `workflows.bats` passes and `git status` stays clean after running each stage locally with the same `VERIFY_RESULTS_DIR`

## 4. Kernel release watch

- [x] 4.1 Write `scripts/kernel-watch.sh` (D5) with an overridable releases URL and explicit timeouts; unit tests with fixture `releases.json` files and a stub `gh` cover each scenario in `specs/kernel-release-watch/spec.md` (new stable, up to date, new series, mainline RC only, end of life or unlisted, duplicate title, unreachable URL, bad format, closed issue with the same title, similar title); shellcheck passes
- [x] 4.2 Write `.github/workflows/kernel-watch.yml` (daily schedule and `workflow_dispatch`, `issues: write` on its job only, `timeout-minutes: 10`); verify `workflows.bats` passes

## 5. Build measurement spike

- [x] 5.1 Write `.github/workflows/build-spike.yml` (D7, `workflow_dispatch` only, `timeout-minutes: 350`) that records the listed measurements and uploads them even when the build fails; verify `workflows.bats` passes and actionlint is clean

## 6. Branch flow and documentation

- [x] 6.1 Declare `Integration branch: master` and `Production branch: master` in `CLAUDE.md`, with local signed merges only, the CI checks and how to bump `ci/channels.lock`; add a CI section to `README.md` (what runs where, why merge buttons break `guix pull`); verify the ASCII-only lint test passes
- [x] 6.2 Document in `docs/ci.md` the maintainer-only GitHub settings (disable merge buttons, approve first-time contributors' workflows, require the `ci` checks on `master`, do not rely on "Require signed commits") and how to run the build spike; verify each setting name against the current GitHub settings page when applying it

## 7. Integration on GitHub

- [x] 7.1 After the maintainer pushes `feat/github-ci` and opens the PR, verify that the four checks run on the PR head, pass, and that the results artifacts are present; record per-job setup and stage times in `docs/results/ci-first-run.md`
- [x] 7.2 Dropped: `kernel-watch.yml` was replaced by `kernel-update.yml` (`publish-kernel-updates-automatically`) before this was tried
- [ ] 7.3 After `build-p14s-kernel-with-clang-full-lto-znver2` is on `master`, trigger `build-spike.yml` and record its measurements in `docs/results/ci-build-spike.md` with the date and runner image

## Workflow follow-up

- The maintainer applies the GitHub settings from 6.2.
- Decide from `docs/results/ci-build-spike.md` whether a follow-up change adds the build or VMs to CI, or a self-hosted runner.
- Archive the change after review.
