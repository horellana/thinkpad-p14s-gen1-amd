# Design

## Context

CI installs one Guix from an image pinned in `ci/channels.lock`. The site keeps three
kernels, newest first, and the site script signs only the path that the pinned Guix
computes for the checked out commit.

## Goals / Non-Goals

**Goals:** a normal `guix pull` ends in a download, apart from the hours between a
change in Guix and the next run, a few hours at most.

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

### D3. The site drops the oldest version first

The kernel being published and the pinned Guix's kernel always stay. The rest stay by
version, highest first, and within a version the last published first. A run that started
before a kernel update and ends after it therefore cannot remove the newer kernel. The
maximum rises from three to five, about 150 MB, well within the 1 GB that Pages allows.

### D4. When it runs

Every six hours, by hand, and when `kernel-update` ends on `master`: the bot's push
starts no workflow, and a new kernel needs its second path at once. Such a start uses
nothing of the other run.

### D5. The kernel is checked and booted

The newest Guix may bring a compiler that nobody tried on this kernel. `build` runs the
`post-build` checks and the emulated level A boot on it, as `kernel-update` does.

### D6. A site that cannot be read stops a publication

A deployment replaces the whole site. Publishing only the new kernel because the old
ones could not be read would remove the other current kernel. The script fails instead,
for every workflow that publishes; only a 404 for `kernels.json` means a new site.
Passing errors are common, so each download is tried three times; a 404 is not repeated.

## Risks / Trade-offs

- [Computing the newest Guix may take several minutes] -> it is measured in task 1.1;
  it only runs in this workflow.
- [The newest Guix is broken] -> the run fails; the kernel for the pinned Guix stays.
- [A site full of one version] -> only the pinned Guix's path is sure to stay; the next
  run publishes the newest Guix's kernel again.
- [A laptop with a Guix between both] -> it may compile; `guix build -n` shows it.
- [The job with the key runs a newer Guix] -> it is authenticated as `guix pull` does,
  and the laptop runs the same Guix as root. Both builds use it too, so the confirmed
  hash does not protect against a bad Guix.

## Migration Plan

After `reuse-built-kernels` and `confirm-kernel-hash-before-publishing`. It works with
or without `publish-kernel-updates-automatically`. Rollback: remove the job.
