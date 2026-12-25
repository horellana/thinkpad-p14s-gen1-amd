# Proposal

## Why

`kernel-build` compiles the kernel in every run that its path filters start, even
when the resulting store path was built before. On 2026-12-25 the same kernel was
compiled in three runs of 27 to 37 minutes. One of them had only changed
documentation and a public key.

## What Changes

- The build gets the kernel as a substitute when the site already has it, signed
  with the repository's key, instead of compiling it.
- Runs of one pull request reuse the kernel that an earlier run of the same pull
  request compiled.
- On `master`, a kernel that is not published yet is always compiled from scratch.
- The `post-build` checks run every time, also on a reused kernel.
- Each run states whether the kernel was compiled, downloaded or reused.

Out of scope:

- Reusing object files between kernel versions (`ccache`). It would put a mutable
  cache inside Guix's isolated build and could change the store path.
- Handing the pull request's kernel to `master` for signing.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `kernel-ci-build`: a kernel that already exists is reused instead of compiled.
  This capability comes from `build-kernel-in-ci`, which has to be archived first.

## Impact

- `.github/workflows/kernel-build.yml`, one new script, `tests/unit/workflows.bats`
  and its rule checker, `docs/ci.md`.
- One more GitHub action, `actions/cache`, pinned by SHA.
- No change to the package, the site's format or the laptop.
