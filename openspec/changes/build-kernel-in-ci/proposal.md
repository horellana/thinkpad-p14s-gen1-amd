# Proposal

## Why

Every kernel update is compiled on the ThinkPad, using all its cores and most of
its memory. A standard GitHub runner built the same kernel in 21 min 56 s, and
Guix gave it the same store path as the installed one, so the laptop could
download the kernel instead of compiling it.

## What Changes

- New workflow that builds the kernel and runs `post-build` on pull requests and
  pushes to `master` that change the package or the Guix pin. It keeps the
  built kernel as an unsigned workflow artifact. It has a read-only token and no
  secrets.
- New maintainer script that takes the artifact of a `master` commit, checks
  where it came from, signs it with a key that stays on the laptop and prepares
  a static substitute site. Publishing is a separate, explicit step.
- New public repository, `horellana/guix-substitutes`, served by GitHub Pages.
  It holds only signed kernels, never the signing key.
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
- `kernel-ci-build`: building and checking the kernel on hosted runners, and
  handing over the result unsigned.
- `kernel-substitutes`: verifying, signing, publishing and consuming the built
  kernel as a Guix substitute.

### Modified Capabilities

None. `continuous-integration` is still in the unarchived change
`add-github-ci`; its rules (read-only token, no secrets, pinned actions,
timeouts) apply to the new workflow unchanged.

## Impact

- New: `.github/workflows/kernel-build.yml`, scripts to export, sign and publish,
  their tests, the public signing key and `docs/substitutes.md`.
- Changed: `CLAUDE.md` and `README.md`.
- Outside this repository: the `horellana/guix-substitutes` repository with GitHub
  Pages, and the substitute URL and public key in the laptop's system
  configuration.
- Trust: the laptop accepts a kernel built on GitHub's machines once the
  maintainer signs it. See `design.md`, D3.
