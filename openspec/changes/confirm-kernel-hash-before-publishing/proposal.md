# Proposal

## Why

CI signs a kernel whose content only the job that compiled it vouches for. The
store path proves which recipe was asked for, not which bytes came out. Kernel
7.3.11 came out bit-for-bit identical in all five builds so far, one on the laptop
and four on GitHub, so a second build can confirm the content before it is signed.

## What Changes

- Before signing, CI requires that a second, separate build gave the same content
  hash for the same store path.
- The pull request's build of the merged commit is that second build. If there is
  none, `master` compiles the kernel a second time.
- If the hashes differ, nothing is published and the run fails naming both.
- A kernel that is already published with that hash needs no new confirmation.

Out of scope:

- Detecting a problem that affects both builds, such as a malicious source,
  compiler, GitHub runner image or a change in this repository.
- Comparing with a build outside GitHub.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `kernel-substitutes`: only a kernel confirmed by a second build is signed.
- `continuous-integration`: a job that looks up earlier runs may read them.

Both come from changes that have to be archived first (`build-kernel-in-ci`,
`add-github-ci`).

## Impact

- `.github/workflows/kernel-build.yml`, one new script,
  `scripts/make-substitute-site.sh`, the workflow rules in
  `tests/unit/workflows.bats`, `docs/ci.md`, `docs/substitutes.md`.
- A kernel that does not build reproducibly can no longer be published.
- A kernel pushed to `master` without a pull request costs two compilations.
