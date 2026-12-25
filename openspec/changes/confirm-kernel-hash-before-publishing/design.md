# Design

## Context

Merges are fast-forward, so the commit on `master` is the commit the pull request
tested. Its `kernel` artifact is kept 14 days and its `kernel.json` names the store
path and content hash.

## Goals / Non-Goals

**Goals:** the job with the key never decides alone; one compilation on `master` in
the usual case; fail closed.

**Non-Goals:** a proof against someone who can change this repository.

## Decisions

### D1. A `confirm` job between `build` and `publish`

It runs only on `master`, has `contents: read` and `actions: read`, and no secret.
It looks for a confirmation in this order:

1. The live site offers the store path and hash, signed by `keys/substitutes.pub`.
2. A successful `kernel-build` run with event `pull_request` and this exact commit
   has an artifact with the same store path. Its hash is compared.
3. It compiles the kernel itself, without this site as a substitute server, and
   compares.

An error while looking (API, network, expired artifact) leads to the next step. A
different hash ends the job at once: it is never answered with another build, which
would let a retry hide it.

The confirming compilation is in the same job, not in a conditional one, so that
`publish` can simply need `build` and `confirm`.

### D2. `publish` receives the confirmed hash

`confirm` outputs the hash, and `make-substitute-site.sh` gets it in the required
variable `SUBSTITUTE_CONFIRMED_HASH` and refuses a missing or another one, before the key is used. The script already recomputes the hash from the
archive.

### D3. An extra permission for reading runs

Downloading another run's artifact needs `actions: read`. The rule checker allows it
only for jobs named in it. `skip-tests-already-passed-on-master` makes the same
change to the rule, with the same text.

### D4. No override

There is no input to publish an unconfirmed kernel. If a version stops being
reproducible, the laptop compiles it, and the difference is investigated.

## Risks / Trade-offs

- [Both builds run on GitHub and from the same commit] -> stated in
  `docs/substitutes.md`; a build on the laptop can still be compared by hand.
- [A kernel version is not reproducible] -> publication stops and the laptop
  compiles. Five builds of one version agreed; no other version was checked.
- [Two compilations for a push without a pull request] -> about an hour of runner
  time; the timeout of `confirm` is that of `build`.
- [The pull request run is a fork's] -> its commit is the one that was merged, and a
  false hash only blocks the publication.

## Migration Plan

After `reuse-built-kernels`, so that a repeated run on `master` compiles nothing.
Without it, a repeated run compiles once in `build` and is confirmed by the site.
Rollback: remove the job and the argument.
