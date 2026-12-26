# Automatic kernel updates

`.github/workflows/kernel-update.yml` takes new kernel.org releases to the
channel without manual steps. Spec and design:
`openspec/changes/publish-kernel-updates-automatically/`.

Status on 2026-12-25: active. The first manual run found nothing to do. No real
update has gone through the workflow yet. See "Setup by the maintainer" and
"What was run".

## What you do

```sh
guix pull
sudo guix system reconfigure /etc/config.scm
```

Then reboot. Nothing is installed on the laptop without this. If you pin your
channels (`docs/install.md`, section 2), refresh `channels.lock` after the pull
and reconfigure through it.

The kernel is downloaded only if the laptop has the substitute key and URL and
your Guix computes a store path that CI published: the one of its pinned Guix or
of the newest Guix. Otherwise Guix compiles it, without asking, which takes
hours. Check first with `guix build -n linux-thinkpad-p14s-gen1-amd`. If it says
the kernel would be built, wait a few hours and pull again (see "The newest
Guix" in `docs/substitutes.md`).

## What happens by itself

Once a day, and when started by hand, on `master` only:

| Job | What it does |
|---|---|
| `plan` | picks the version from kernel.org's list, or ends |
| `prepare` | runs `scripts/update-linux.sh`, which checks kernel.org's signature; no keys |
| `commit` | checks that only allowed lines and files change, then signs with the bot's key; pushes nothing |
| `test` | the `unit`, `integration` and `slow` stages |
| `build` | compiles the kernel, checks it, and boots it in an emulated VM (the ten level A checks) |
| `confirm` | needs a second build with the same hash |
| `publish` | signs the kernel with the substitute key and deploys the site |
| `advance` | pushes the bot's commit to `master`, only when the live site serves this kernel with the confirmed hash (it waits up to 15 minutes) |
| `report` | opens or closes issues |

After each run on `master`, `kernel-newest-guix.yml` starts and publishes the
kernel for the newest Guix too, if the site lacks it. It also runs every six
hours.

`master` moves last, so `guix pull` does not name a kernel that is not on the
site. If any job before `advance` fails, `master` does not change. If somebody
else pushed to `master` during a run, `advance` fails and the next run starts
again.

Which version:

- every release of the packaged series, without a waiting period;
- a newer stable series (7.4, 7.5, ...) once it has a point release, or as soon
  as it is stable if the packaged series is end of life or no longer listed;
- never a release candidate or an older series.

A new series regenerates the defconfig and then runs
`scripts/modules-by-default.sh`: an option that can be a module becomes one, so a
driver that Linux now builds in by default does too. The exceptions are in
`builtin-options.list`. A series that no longer has a listed option, or cannot
build it in, stops the update, and the run's log names the option. A point
release converts nothing.

A new series also stops if it loses an option that the defconfig sets to `y` or `m`
and `ci/accepted-lost-options.txt` does not list. Point releases of the current
series then go on. They also go first after a new series failed for another
reason.

A commit of the bot is titled `chore: update the kernel to <version>`. It changes
the version and hash in `linux.scm`, adds the kernel.org signature and, on a
series change, may change the defconfig. A push by the workflow starts no other
workflow, so `ci` does not run for it on `master`.

## What the VM test cannot show

The boot test runs on an emulated CPU and virtual devices. It says nothing about
sound, Wi-Fi, the camera or the display of the real laptop, nor about its
suspend and hibernation. Nobody has booted the kernel on a ThinkPad when it
reaches `master`. Level B and the `system-build` stage do not run either. After
a reboot, `scripts/smoke-check.sh` and `docs/manual-checks.md` check the real
machine.

## Pause

Set the repository variable `KERNEL_UPDATE_PAUSED` to `true`. It is optional:
unset, or with any other value, the updates run.

```sh
gh variable set KERNEL_UPDATE_PAUSED --body true     # pause
gh variable delete KERNEL_UPDATE_PAUSED     # resume
```

A paused workflow runs no job, also when started by hand, and touches no issue.
Pausing is meant for the next run: cancel one that has started with
`gh run cancel RUN-ID`.

The variable does not pause `kernel-newest-guix.yml`, which changes the site but
not the repository.

## Start by hand

Actions tab, "kernel-update", "Run workflow" on `master`, or:

```sh
gh workflow run kernel-update.yml --ref master
```

GitHub disables a schedule after 60 days without activity in the repository;
enable the workflow again in the Actions tab.

If a run fails for a passing reason, "Re-run failed jobs" repeats only those
jobs. Do not use it when `publish` failed: the site would be uploaded twice under
one name. Start a new run instead, or wait for the next one.

## Skip a version

Add it, for example `7.3.13`, on its own line in
`ci/skipped-kernel-versions.txt`, in a signed commit on `master`. Only that exact
version is skipped; a later release is still taken. A bad line makes the run
fail. Closing an issue does not skip anything.

## Accept a lost option

The issue `linux series <x.y> update stopped` lists the options. If the laptop
does not need them, add each as a `CONFIG_X` line to
`ci/accepted-lost-options.txt`, with a comment that says why, in a signed commit
on `master`. The next run tries the series again. If it needs one, leave the
series stopped and change the configuration yourself (`docs/modprobed-db.md`).

## A listed built-in option is gone

The issue is `linux <version> update stopped` and the run's log names the option.
`ci/accepted-lost-options.txt` does not help here. Remove or replace its line in
`builtin-options.list`, in a signed commit on `master`, after checking what the
reason on that line needs. If the defconfig also sets the option, the series may
then stop as in "Accept a lost option".

## Go back to the previous kernel

1. At boot, pick the previous system generation in the GRUB menu, or run
   `sudo guix system roll-back` and reboot. This changes only the laptop: the
   next reconfigure brings the new kernel back.
2. To take it out of the channel: pause the updates, `git revert` the bot's
   commit, add the version to `ci/skipped-kernel-versions.txt`, commit signed,
   push, and resume. Without the skip line the next run takes the version again.
3. `guix pull` and reconfigure. Keep the old generation until you have done so.

To stay on a series, a skip line is not enough, because each later release is
still taken: pause the updates.

## Issues

The workflow opens one issue per version or series; a repeat of the same failure
opens no second one. The issue names the job that failed and links the run. If
the packaged series is end of life or no longer listed, the title ends in
`(packaged series ended)` or `(packaged series not listed)`, and an issue opened
before that does not hide the new one: no more fixes come until you act.

| Title | Meaning | What to do |
|---|---|---|
| `linux <version> update stopped` | a job failed for this version | read the run's log; the next run tries again |
| `linux series <x.y> update stopped` | the new series would lose options | see "Accept a lost option" |
| `linux update check failed` | no version was picked, for example kernel.org did not answer | usually nothing; the next run tries again |

An issue is closed by a run without failures: one that takes that version or a
newer one, or one that takes nothing while the packaged version is that one or
newer (`linux update check failed` is closed by any such run). Only issues that
the workflow opened count. A hash
difference in `confirm` needs attention: see "The second build" in `docs/ci.md`.

## Setup by the maintainer

Steps 2 to 5 were done on 2026-12-25; step 3 ran from a script equal to the
commands below. The updates are active since that day (step 7). Do it in this order, from a clean checkout of the repository.

1. Turn on two-factor authentication for the GitHub account.
2. In the repository settings, under Environments, create `channel-updates` and
   restrict its deployment branches to `master`. Do this before the workflow
   reaches `master`: GitHub creates a missing environment by itself, without any
   restriction.
3. Create a key made only for the bot, with no passphrase, in a new directory in
   memory that is then deleted. The commands send the private key straight to
   GitHub. Do not print it, paste it into a chat or let it reach a log.

   ```sh
   dir=$(mktemp -d "${XDG_RUNTIME_DIR:?}/bot-key.XXXXXX")
   GNUPGHOME="$dir" gpg --batch --pinentry-mode loopback --passphrase '' \
     --quick-generate-key 'Kernel update bot <kernel-update-bot@noreply.invalid>' \
     ed25519 sign never
   GNUPGHOME="$dir" gpg --batch --armor --export-secret-keys |
     gh secret set KERNEL_UPDATE_SIGNING_KEY --env channel-updates
   GNUPGHOME="$dir" gpg --batch --armor --export >"$HOME/kernel-update-bot.key"
   GNUPGHOME="$dir" gpg --fingerprint      # note it for step 5
   GNUPGHOME="$dir" gpgconf --kill all
   rm -r "$dir"
   ```

4. Add the public key to the `keyring` branch and push it:

   ```sh
   tmp=$(mktemp -d)
   git worktree add "$tmp/keyring" keyring
   cp "$HOME/kernel-update-bot.key" "$tmp/keyring/"
   git -C "$tmp/keyring" add kernel-update-bot.key
   git -C "$tmp/keyring" commit -S -m 'chore: add the kernel update bot key'
   git -C "$tmp/keyring" push origin keyring
   git worktree remove "$tmp/keyring"
   ```

5. Authorize the bot: add its fingerprint to `.guix-authorizations`, next to
   yours, and push that in a commit signed with your key.

   ```scheme
   (authorizations
    (version 0)
    (("8D21 3830 A8C5 37BD 9C68  3D31 DDD6 A68B 1976 7006"
      (name "hector"))
     ("THE BOT'S FINGERPRINT"
      (name "kernel-update-bot"))))
   ```

6. The substitute key and Pages must be set up (`docs/substitutes.md`).
7. Set `KERNEL_UPDATE_PAUSED` to `true` before the workflow is merged. After the
   merge, check the steps above. A paused workflow cannot be tried: a run started
   by hand skips every job. So unset the variable, start the workflow by hand
   ("Start by hand") and watch that run to its end. Set the variable again if
   anything is wrong.

A branch rule on `master` that requires status checks would reject the push of
`advance`, because the bot's commit has no `ci` run. This has not been tried.

## Revoking the bot

1. Pause the updates.
2. Remove the bot's entry from `.guix-authorizations`, in a commit signed with
   your key, and push it.
3. `gh secret delete KERNEL_UPDATE_SIGNING_KEY --env channel-updates`.

Leave the bot's public key in the `keyring` branch: without it, the commits it
already signed fail authentication and so does `guix pull`. Those commits stay
valid with the key there. An expiry date on the key would not help, because Guix
accepts commits signed with an expired key.

## If the bot's key or the GitHub account is taken over

Guix cannot limit a key to some files. The check in `commit` stops a bad update,
not somebody who holds the key. It allows only the version, the hash, the kernel's
signature file and, on a series change, defconfig lines without new text values.
It does not see a harmful `y` or `m` option, or a harmful kernel that kernel.org
signed.

- With the bot's key and a way to push, somebody can change anything in the
  channel. That code runs on the laptop at `guix pull` and as root at
  `reconfigure`.
- It can also remove your authorization from `.guix-authorizations`. Guix accepts
  that commit and then rejects your next one.
- Control of the GitHub account or repository gives both secrets, and so the
  substitute key too (`docs/substitutes.md`).

Do not pull or reconfigure. Recover the account, pause, and revoke both keys
("Revoking the bot", and "Rotating the key" in `docs/substitutes.md`). Check the
history of `master` for commits you do not know. If a bad commit is there,
`master` has to be rewritten to the last good one, or the channel needs a new
introduction; a laptop that already pulled it sees the rewrite as a downgrade.
Neither recovery has been tried.

## Script settings

For running the scripts by hand and for tests. All are optional.

| Variable | Default when unset | Use |
|---|---|---|
| `KERNEL_UPDATE_RELEASES_URL` | `https://www.kernel.org/releases.json` | release list of `pick-kernel-update.sh` |
| `KERNEL_UPDATE_SKIP_FILE` | `ci/skipped-kernel-versions.txt` | skip list of the same script |
| `KERNEL_UPDATE_FAILED_VERSIONS` | empty: no series has failed | versions that give way to a pending point release; separated by white space |

`report-kernel-update.sh` calls `gh`, which needs `GH_TOKEN` in the workflow.

## What was run

- The level A boot under emulation (`VM_A_ACCEL=tcg
  scripts/vm/run-level-a.sh`) with the 7.3.11 kernel: the ten checks passed on
  the laptop in 126 s and on a hosted runner in 144 s
  (`docs/results/emulated-boot.md`).
- `scripts/prepare-kernel-update.sh` with the real 7.4, on the laptop: 89 s; it
  lost only the three accepted options. That kernel was not compiled.
- The key commands of setup step 3, with a scratch directory and without the
  `gh` command. The key was deleted.

- Setup steps 2 to 5, for real. The environment allows only `master`.
- The workflow on GitHub, started by hand (run 51867879077): it found nothing to
  do and ended green in under half a minute.

Not run: a real update through the workflow (none of the jobs that sign, build,
publish or push), a request for the secret from another branch, revocation and
recovery.
