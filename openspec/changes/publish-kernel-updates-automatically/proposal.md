# Proposal

## Why

kernel.org published 7.3.1 to 7.3.11 in eight weeks, and most of these releases carry
security fixes. Today each one needs the maintainer to run the update, open a pull
request and merge it. The maintainer wants `guix pull` and
`guix system reconfigure` to be enough.

## What Changes

- A daily workflow follows kernel.org's stable branch without manual steps: it
  prepares the update, tests it, builds the kernel twice, publishes it signed and
  only then advances `master`. So `guix pull` never offers a version that still has
  to be compiled.
- Every release of the packaged series is taken. No attempt is made to tell security
  releases apart: kernel.org does not mark them reliably.
- A new stable series is taken from its first point release (`7.4.1`), or earlier if
  the packaged series has reached its end of life.
- An update stops, with an issue, if a check fails or if a new series would drop an
  option that the repository's configuration enables.
- **BREAKING**: commits by an update bot, signed with its own key, are authorized in
  the channel.
- The daily release watch is replaced: issues are opened only when an update stopped.

Out of scope:

- Installing anything on the laptop. It changes only when its owner reconfigures.
- Long-term series, release candidates, Clang and LTO.
- Updating Guix's own pin (`publish-kernels-for-current-guix`).

## Capabilities

### New Capabilities

- `kernel-auto-update`: takes new stable kernels from kernel.org to the channel
  without manual steps, and stops when it should not go on alone.

### Modified Capabilities

- `kernel-release-watch`: replaced by the new capability.
- `continuous-integration`: one job may push a checked update to `master`.

Needs `build-kernel-in-ci`, `reuse-built-kernels` and
`confirm-kernel-hash-before-publishing` first.

## Impact

- New workflow and scripts, `scripts/update-linux.sh`, `.guix-authorizations`, the
  `keyring` branch, the workflow rules, `CLAUDE.md`, `docs/`.
- A second secret on GitHub: the bot's commit signing key.
- Kernels that nobody has booted reach the channel. The previous system generation
  in the boot menu is the way back.
