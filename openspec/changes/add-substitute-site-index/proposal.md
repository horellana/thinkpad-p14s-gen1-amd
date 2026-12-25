# Proposal

## Why

<https://horellana.github.io/thinkpad-p14s-gen1-amd/> answers 404, because the site
only holds the files Guix asks for. Someone who opens it cannot tell whether it is
broken, what it offers or what trusting it means.

## What Changes

- The site gets one plain HTML page, written by the same script as the rest of the
  site at every publication. It has no JavaScript and loads nothing from elsewhere.
- It says what the kernel is and for which laptop, lists the published kernels, and
  shows the server's URL, the public key and the Guix configuration to use them.
- It warns that authorizing the key trusts its holder with any package, and that the
  kernel may not boot on another machine.

Out of scope: styling beyond readable defaults, a directory listing, build logs,
statistics, a custom domain.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `kernel-substitutes`: the site explains itself to a person. This capability comes
  from `build-kernel-in-ci`, which has to be archived first.

## Impact

- `scripts/make-substitute-site.sh`, one HTML template, their tests,
  `docs/substitutes.md`.
- What Guix reads does not change.
