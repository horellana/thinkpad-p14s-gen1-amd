# Design

## Context

`guix pull` accepts only commits signed by a key in `.guix-authorizations`, which today
holds the maintainer's. `scripts/update-linux.sh` prepares an update, but always takes
`latest_stable`, which is 7.4 while 7.3 is maintained. Hosted runners cannot run the
VM tests with KVM.

This departs on purpose from the maintainer's own rule that nothing reaches a
production branch without their approval. They asked for it on 2026-12-25, for kernel
updates only.

## Goals / Non-Goals

**Goals:** the owner of the laptop only pulls and reconfigures; no window in which the
channel names an unpublished kernel; a doubtful update waits for a person.

**Non-Goals:** proving that a kernel boots on the laptop; choosing between fixes.

## Decisions

### D1. One daily workflow, in this order

1. `plan` (read-only): picks the version, or ends.
2. `prepare` (read-only, no secrets): runs `update-linux.sh` for that version, which
   checks kernel.org's signature, and hands over a patch.
3. `commit` (bot key): checks the patch against the allowed changes, commits it on top
   of `master` and signs it. The commit is handed over as a bundle, not pushed.
4. `test`, `build` and `confirm` (no secrets): the test stages, and two separate
   builds with equal hashes.
5. `publish` (substitute key): authenticates the commit, signs the kernel, deploys.
6. `advance` (`contents: write`, no secrets): pushes that commit to `master`, only as a
   fast-forward.
7. `report` (`issues: write`): on failure. `plan` reads the open issues (`issues: read`).

If `master` moved meanwhile, `advance` fails and the next run starts again. The extra
kernel on the site is harmless.

A push made with `GITHUB_TOKEN` starts no other workflow. That is why everything runs
before it, in this workflow.

### D2. A separate bot key, in its own environment

The bot has an OpenPGP key of its own, stored in the environment `channel-updates`,
restricted to `master`. Its public half goes to the `keyring` branch, and the
maintainer signs the commit that authorizes it. It can be revoked without touching the
maintainer's key. The jobs with a secret do not build or run anything of the new
kernel.

Guix cannot limit a key to some files: whoever holds this one can change the whole
channel, whose code runs on the laptop at `guix pull` and as root at `reconfigure`. The
check in `commit` protects against a bad update, not against someone who controls the
GitHub account. The substitute key already had a similar reach (`docs/substitutes.md`);
what is lost is the maintainer's signature as an independent barrier.

Alternative: the CI prepares and publishes, and the maintainer signs with one command.
It keeps that barrier. The maintainer chose full automation.

### D3. Which version

The newest release of the packaged series, or of a newer stable series once it has a
point release or the packaged one has ended. Point releases are taken without a waiting
period: fixes arrive sooner, and so do regressions.

`latest_stable` in kernel.org's list is not used: on 2026-12-25 it named 7.4, which was
listed as mainline. If the update to a new series failed before, a pending release of
the packaged series goes first, so a broken series does not hold back fixes.

### D4. Losing an option stops a series change

`required-options.txt` covers what the laptop needs to boot and work, not everything
enabled. For a new series the full configurations before and after are compared. An
option that the defconfig sets to `y` or `m` and that is gone or off stops the change,
unless it is in a list of accepted losses. A renamed option also stops it, which costs
one manual decision.

Other lost options are only printed. At least 18 options of the built 7.3.11 do not
exist in 7.4, 15 of them internal ones that nobody can set, so counting all would stop
practically every series.

The list starts with three options:

- `ANDROID_BINDER_IPC` and `ANDROID_BINDERFS`: 7.4 replaced the C driver with one that
  needs Rust. They serve Android containers such as Waydroid, which the maintainer does
  not use (2026-12-25).
- `VME_BUS`: a bus of industrial computers, which the laptop does not have.

### D5. Pause and skip

A repository variable pauses the workflow. A file in the repository lists skipped
versions, so a revert is not undone on the next day.

### D6. Boot test under emulation, if it works

QEMU without KVM may emulate the CPU flags that the kernel needs. If task 1.1 shows
that the level A boot passes on a runner in reasonable time, it becomes a condition of
`publish`. If not, updates are published unbooted, and this is documented.

Settled on 2026-12-25: the ten checks pass on a runner in 2 min 24 s
(`docs/results/emulated-boot.md`), so the boot is a condition of `publish`.

## Risks / Trade-offs

- [A kernel does not boot or breaks a device] -> choose the previous generation in the
  boot menu, revert, and list the version as skipped.
- [GitHub account or repository taken over] -> the attacker can change the channel.
  Two-factor authentication; `docs/` describes how to revoke both keys.
- [A compromised `prepare`, which runs the new tree's Makefiles] -> `commit` checks the
  patch with the base commit's scripts: only the version, the hash, the signature file
  and defconfig lines without new text values. A changed `y`/`m` option can still pass;
  the required options, the hash and the source signature are checked in `build`.
- [A compromised kernel.org release] -> its signature is checked; its content is not.
- [Two builds and the tests per release] -> about an hour of runner time, every five
  days on average.
- [GitHub disables schedules after 60 days without activity] -> the bot's commits count
  as activity; a manual start enables it again.
- [Updates stop without notice] -> the site's page and the issue show the last version.

## Migration Plan

1. Run the workflow without `commit`, `publish` and `advance` for one release.
2. With the maintainer: create the bot key, its environment, the `keyring` entry and
   the authorization.
3. Enable it for point releases, then for series.
4. Remove `kernel-watch`.

Rollback: pause it, remove the bot from `.guix-authorizations` and delete the secret.
Commits it already signed stay valid.
