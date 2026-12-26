# Proposal

## Why

The laptop downloads the kernel only if its Guix computes the same store path as CI's,
which is pinned. When Guix changes the compiler or another tool of the recipe, a normal
`guix pull` leads to another path and the laptop compiles the kernel.

## What Changes

- A job, every six hours and after an automatic update, computes the kernel's store path with the newest Guix. If the site does
  not offer it, CI builds the kernel with that Guix and publishes it as well.
- The site keeps the packaged version for both Guix revisions, besides earlier kernels.
- The pin in `ci/channels.lock` stays the one the tests use, and is still raised by
  hand.

Out of scope: every Guix revision in between, and other branches of Guix.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `kernel-substitutes`: the packaged kernel is also offered for the newest Guix.

Needs `build-kernel-in-ci`, `reuse-built-kernels` and
`confirm-kernel-hash-before-publishing` first.

## Impact

- One workflow job, `scripts/make-substitute-site.sh` and its helpers, `docs/`.
- Usually no compilation: from 2026-11-27 to 2026-12-23, 590 commits of Guix changed
  one file of the recipe, which the package no longer uses.
