# Proposal

## Why

Every kernel update is compiled on the ThinkPad, using all its cores and most of
its memory. A standard GitHub runner built the same kernel in 21 min 56 s, and
Guix gave it the same store path as the installed one, so the laptop could
download the kernel instead of compiling it.

## What Changes

- New workflow that builds the kernel and runs `post-build` on pull requests and
  pushes to `master` that change the package or the Guix pin.
- On `master` only, a second job signs the built kernel and publishes it on this
  repository's GitHub Pages site. The signing key is a GitHub secret that only that
  job can read.
- The workflow rules change to allow that one secret and the Pages permissions in
  that one job.
- Documentation: how to authorize the key, check that a substitute will be used,
  rotate the key and go back to local builds.

Out of scope:

- Clang and full LTO. This change covers the GCC kernel on `master`.
- Booting VMs in CI. Levels A and B need AMD CPU flags (`sse4a`, `clzero`) that
  the measured Intel runner does not have. They stay on the laptop, where they can
  run against the downloaded kernel.
- Installing anything on the laptop automatically, and building other packages.

## Capabilities

### New Capabilities
- `kernel-ci-build`: building and checking the kernel on hosted runners.
- `kernel-substitutes`: signing, publishing and consuming the built kernel as a
  Guix substitute.

### Modified Capabilities
- `continuous-integration`: the least-privilege rule allows the signing secret and
  the Pages permissions in the publish job. That capability is still in the
  unarchived change `add-github-ci`, which must be archived first.

## Impact

- New: `.github/workflows/kernel-build.yml`, scripts to export the kernel and make
  the signed site, their tests, the public signing key and `docs/substitutes.md`.
- Changed: the workflow rules in `tests/unit/workflows.bats` and its helpers,
  `CLAUDE.md` and `README.md`.
- GitHub settings: Pages, and an environment holding the signing key.
- Outside this repository: the substitute URL and public key in the laptop's system
  configuration.
- Trust: the laptop trusts what GitHub signs. Whoever controls the repository can
  make it accept any package, not only the kernel. See `design.md`, D3.
