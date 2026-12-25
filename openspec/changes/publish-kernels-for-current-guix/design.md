# Design

## Context

CI installs one Guix from an image pinned in `ci/channels.lock`. The site keeps three
kernels, newest first, and the site script signs only the path that the pinned Guix
computes for the checked out commit.

## Goals / Non-Goals

**Goals:** a normal `guix pull` ends in a download, apart from the hours between a
change in Guix and the next daily run.

**Non-Goals:** testing the channel against the newest Guix.

## Decisions

### D1. `guix time-machine` with the newest commit

The job resolves Guix's newest commit once and uses it by hash in every step.
`time-machine` authenticates it, and Guix's servers usually have it built. Computing
the path needs no kernel source build.

Alternative: raise the pin and rebuild the CI image daily. Rejected: it needs a Docker
Hub credential in CI and would change the Guix under the tests every day.

### D2. The expected path is computed with a named Guix

`make-substitute-site.sh` gets the Guix commit from the description, accepts only the
pinned one or the one resolved in D1, and computes the expected path with it. The rest
of its checks do not change, including the confirmed hash.

### D3. The site marks what is current

A kernel is current if its version, which its store path shows, is the packaged one. Any
publication can tell, without computing the path for the other Guix. Other kernels are
dropped first, and the path being published always stays. The maximum
rises from three to five, about 150 MB, well within the 1 GB that Pages allows.

## Risks / Trade-offs

- [Computing the newest Guix may take several minutes] -> it is measured in task 1.1;
  it runs once a day and only then.
- [The newest Guix is broken] -> the run fails; the kernel for the pinned Guix stays.
- [A laptop with a Guix between both] -> it may compile; `guix build -n` shows it.
- [The job with the key runs a newer Guix] -> it is authenticated as `guix pull` does.

## Migration Plan

After `reuse-built-kernels` and `confirm-kernel-hash-before-publishing`. It works with
or without `publish-kernel-updates-automatically`. Rollback: remove the job.
