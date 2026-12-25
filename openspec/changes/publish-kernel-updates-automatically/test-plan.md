# Shared part: facts checked on 2026-12-25

I changed nothing in the repository. Experiments ran in the scratchpad with throwaway keys. No gh calls.

| # | Fact | How | Effect |
|---|---|---|---|
| F1 | `releases.json` now lists **7.4 as `mainline`, `iseol:false`**, and `latest_stable` is 7.4. 7.3.11 is the only `stable` entry. | Live file | Never use `latest_stable`. A final x.y may carry the moniker `mainline`. |
| F2 | Ended series stay listed for a while with `iseol:true` (5.15.227 and 5.10.276 today, both `longterm`). I saw no live ended `stable` entry. | Live file | Test "ended" and "unlisted" separately. |
| F3 | **D4's literal rule would stop 7.4 on at least 18 options, not 2.** They are enabled in the built 7.3.11 and defined in no 7.4 Kconfig. 15 have no prompt (`PER_VMA_LOCK`, `HAVE_KVM_MSI`, `KVM_MMIO`...). The other three are the two Binder options and **`VME_BUS`**; only these three are in our defconfig. | Text comparison of both trees' Kconfig files; 7.4 signature verified | Questions 1 and 2. It is a lower bound: I did not run `olddefconfig`, so options switched off by a dependency are unknown. |
| F4 | Why Binder disappears: 7.4 has no C driver any more, only `ANDROID_BINDER_IPC_RUST`, which needs `RUST`. | 7.4 `drivers/android/Kconfig` | Closes "not investigated" in D4. |
| F5 | QEMU 10.2.1 TCG, `-cpu max`: has `bmi1 bmi2 abm popcnt movbe adx sse4a svm npt`. **`clzero` is missing** in every model. | QMP model expansion | The flag precheck on the Clang branch would refuse TCG because of `clzero`. |
| F6 | The built 7.3.11 (GCC build) runs under TCG with `max` and with `EPYC-Rome` up to the expected "no root" panic, about 2 s of guest time on this laptop. | Two boots of 3 s | D6 looks feasible. Not shown: the ten checks, a runner's speed, a `-march=znver2` build. I did not build the initramfs, because `make-initramfs.sh` calls `guix gc -R`. |
| F7 | `kernel-watch.sh`'s regex `^...$` in jq accepts `"7.4.1\n"`. Bash arithmetic wraps silently on 20-digit numbers. | jq and bash | New code uses `\A..\z` and at most 4 digits per part. |
| F8 | `git apply --cached` refuses `../x` and `.git/...`, but accepts mode changes, symlinks, gitlinks, renames and type changes. `git diff --cached --raw --no-renames` shows all of them. | Temporary index | Check the resulting tree, not the patch text. |
| F9 | A non-forced push of a commit whose base is no longer `master` is rejected and changes nothing. | Local bare repository | No lease or lock is needed. |
| F10 | `git ls-remote` for Guix prints a redirect warning on stderr (to codeberg.org). | Live | Parse stdout only. |

**Guix authentication** (`guix git authenticate`, fresh cache each time; M = maintainer, B = bot):

| Case | Result |
|---|---|
| B's commit, parent does not authorize B | Rejected |
| B's commit that adds B itself | Rejected |
| B on top of M's authorizing commit | Accepted |
| B on top of a later commit by M | Accepted |
| After M removes B: B's old commits / a new one | Accepted / rejected |
| B's merge with a parent that does not authorize B | Rejected |
| B removes M from the file | **Accepted**, and M's next commit is rejected |
| Key past its expiry date | **Accepted**: expiry is no protection |
| B's key deleted from the `keyring` branch | **B's old commits fail**: revoking must leave the public key there |

The last three belong in the revocation document (task 4.1).

**Gap in today's `update-linux.sh`:** the signature covers a tarball's content, not the requested version. A mirror could serve the genuine, signed 7.3.6 as 7.3.12. `post-build` should notice through the release directory, but only after a build. T350 closes it early.

**Test levels**
- Unit: `guix shell --pure -m manifest.scm -- bats -r tests/unit`. It has git, gpg and jq, but no guix or make. The three files update-linux, kernel-watch and workflows have 172 tests, took 68 s and pass.
- Integration: real guix, offline.
- Slow: real kernel source, never downloads.
- GitHub-only: by hand, recorded in `docs/results/`.

M = must, S = should.


# Change 1: publish-kernel-updates-automatically (CI-T330 to CI-T409)

## 1. Stages

| Stage | Content | Tasks |
|---|---|---|
| 1, now | All scripts below, the two lists, the level A emulation switch | 1.1 (preparation), 1.2, 2.1-2.4, script part of 3.3 and 3.4 |
| 2, after both dependencies | Rule checker, workflow, publication, key, docs, removal of `kernel-watch` | 3.1-3.4, 4.x |

Scripts that sign and push can be merged in stage 1: nothing calls them, and they are tested with throwaway keys and local repositories.

## 2. Interfaces (stage 1)

Common rules:
- Exit 0 is success, 1 failure, 2 usage. Other codes are named below.
- Messages go to stderr; stdout is only the stated output.
- A version is `\A[1-9][0-9]{0,3}\.(0|[1-9][0-9]{0,3})(\.[1-9][0-9]{0,3})?\z`, so `7.4.0` and `07.4` are invalid.

| Script | Arguments and environment | Stdout | Special exits |
|---|---|---|---|
| `scripts/pick-kernel-update.sh` | No arguments. `KERNEL_UPDATE_RELEASES_URL`, `KERNEL_UPDATE_SKIP_FILE` (default `ci/skipped-kernel-versions.txt`) | `packaged V`, `status maintained\|ended\|unlisted`, then 0 to 2 lines `candidate series V`, `candidate point V`, in the order to try | 0 also when there is no candidate |
| `scripts/update-linux.sh` | New: `--to VERSION` (does not read releases.json), `--save-configs DIR` (series change only: full `old.config` and `new.config`) | As today | As today |
| `scripts/compare-kernel-options.sh` | `OLD NEW ACCEPTED_FILE`. Lost = `y` or `m` in OLD, absent or not set in NEW | `lost CONFIG_X gone\|off`, `accepted CONFIG_X gone\|off`, sorted | 3: something lost |
| `scripts/check-kernel-update.sh` | `PATCH VERSION`, against HEAD, through a temporary index | `tree <40 hex>`: the tree that was checked | 1: refused, with the reason |
| `scripts/commit-kernel-update.sh` | `PATCH VERSION KEY_FILE OUT_BUNDLE`. Runs the check, then commits exactly the printed tree | Commit id | |
| `scripts/advance-channel.sh` | `BUNDLE COMMIT REMOTE` | | 4: `master` moved |
| `scripts/report-kernel-update.sh` | `stopped VERSION\|- STEP RUN_URL STATUS [LOST_FILE]`, or `resolved VERSION` (taken, or nothing new). `GH_TOKEN` | | |
| `scripts/prepare-kernel-update.sh` | `PLAN_FILE OUT_DIR` (absent or empty), PLAN_FILE = the picker's output. Works in a temporary clone | Files `update.patch`, `version`; `blocked.txt` (version and lost options) if a series was refused | 3: only a blocked series, no patch |
| `scripts/vm/run-level-a.sh` | New: `VM_A_ACCEL=kvm\|tcg` (default `kvm`; `tcg` uses `-accel tcg -cpu max`) | As today | |

**Data files:** `ci/skipped-kernel-versions.txt` has one version per line. `ci/accepted-lost-options.txt` has one `CONFIG_X` per line. Both allow `#` comments, and a malformed line is an error.

**Allowed change:**
- `linux.scm` is modified only in the version and hash lines.
- `keys/signatures/linux-VERSION.tar.sign` is added.
- The defconfig may be modified only if x.y changes.
- Every mode is 100644.

**Issue titles:**
- `linux VERSION update stopped`
- `linux series X.Y update stopped`, for lost options
- `linux update check failed`, when there is no version

## 3. Stage 1 cases

### Choose: unit, `tests/unit/pick-kernel-update.bats`

| ID | Asserts | Pri | Why |
|---|---|---|---|
| T330 | 7.3.11 with 7.3.12 listed gives one `point`; packaged 7.4 with 7.4.1 also | M | Main case |
| T331 | Nothing newer, or only an older one: no candidate, exit 0 | M | Must not build |
| T332 | Recorded live file (F1): no candidate although `latest_stable` is 7.4 | M | Today's real trap |
| T333 | 7.4.1 and 7.3.12: `series`, then `point` | M | Allows the fallback |
| T334 | Packaged ended, and separately unlisted: 7.4 is taken with moniker `stable` and with `mainline`; the status line is right | M | Spec scenario |
| T335 | Ended and only `7.5-rc1`: no candidate, `status ended`, exit 0 | M | Boundary |
| T336 | Release candidates, linux-next and older series, `longterm` included: never | M | Spec |
| T337 | Numeric order: 7.3.10 > 7.3.9, 7.10 > 7.9, 8.0.1 > 7.20.3 | M | |
| T338 | Packaged or newer series listed as `longterm`: still followed; 7.5.1 is taken from a longterm 7.4 | M | The maintainer's own scenario |
| T339 | Several newer series: newest with a point release; an ended one is not chosen; x.y without one only if no other exists | M | Section 6, point 1 |
| T340 | Skipped point release: none until a later one. Skipped series release: next eligible one. Comments work; a missing file or bad line is exit 1 | M | A typo must not undo a skip |
| T341 | HTML, empty, truncated, no `releases`, wrong types, nothing usable: exit 1, no stdout | M | Untrusted input |
| T342 | Hostile versions (`7.4.1; x`, `$(x)`, `../7.4.1`, `7.4.1\n`, `07.4.1`, 20 digits, 4 parts, non-string): never printed, nothing executed; valid entries beside them still work | M | F7 |
| T343 | Unreachable or timed out: exit 1 naming the URL. Curl has both timeouts and a size limit | M | |
| T344 | Changes nothing in the repository; missing or unreadable `%linux-version` is exit 1 | S | |

### Take a version: unit, `tests/unit/update-linux-to.bats`

| ID | Asserts | Pri | Why |
|---|---|---|---|
| T345 | `--to 7.3.12` with `latest_stable` 7.4 updates to 7.3.12 and never requests releases.json | M | Reason for the option |
| T346 | `--to` the packaged version: up to date, exit 0, unchanged | M | Repetition |
| T347 | `--to` an older version: exit 1, unchanged | M | |
| T348 | Hostile or invalid value (list of T342), missing or repeated: exit 2, nothing fetched, unchanged | M | Ends up in URLs and `sed` |
| T349 | Series change with `--save-configs`: both full configurations. Point release: none. A non-empty DIR is refused | M | Input of the comparison |
| T350 | Genuine signed 7.3.7 served as 7.3.12: refused, unchanged; also without `--to` | M | Downgrade gap above |
| T351 | Bad signature or 404 with `--to`: exit 1, unchanged, no leftovers | M | Same guarantees |
| T352 | Without `--to`, T26-T47 and T135-T136 pass **unedited** | M | Default unchanged; no new test |

### Compare options: unit, `tests/unit/compare-kernel-options.bats`

| ID | Asserts | Pri | Why |
|---|---|---|---|
| T353 | `y` and `m`, each gone and off: all four named, exit 3 | M | |
| T354 | `y`/`m` swapped, new options, changed numbers and strings: exit 0 | M | Avoids false stops |
| T355 | Accepted and other losses together: exit 3, only the other is `lost`. All accepted: exit 0 | M | |
| T356 | A renamed option is lost | M | D4 |
| T357 | OLD or NEW missing, empty or without options: exit 1 | M | An empty OLD would pass everything |
| T358 | Accepting `ANDROID_BINDER_IPC` does not accept `..._RUST`; list missing or malformed: exit 1 | M | Whole-name match |
| T359 | The committed list holds exactly what was agreed (question 2) | M | |
| T360 | **Slow**, `tests/integration/kernel-option-losses.bats`: real 7.3 and 7.4 configurations; finds both Binder options, accepts them, prints the rest. Skips without `KERNEL_NEXT_SOURCE_TARBALL` | M | Only real Kconfig shows dependency losses (F3) |

### Allowed changes: unit, `tests/unit/check-kernel-update.bats`

| ID | Asserts | Pri | Why |
|---|---|---|---|
| T361 | Valid point release passes; the printed tree equals the applied patch | M | |
| T362 | Valid series change passes, with and without a defconfig change | M | |
| T363 | Extra file refused and named: workflow, `.guix-authorizations`, script, second signature, new `.scm` | M | Bot key can change the whole channel |
| T364 | Any other change in `linux.scm` refused: third line, code after the version on its line, second define, CRLF, final newline | M | This file runs at `guix pull` |
| T365 | Mode change, symlink, gitlink, rename, deletion, file turned into symlink: refused, on allowed paths too | M | F8 |
| T366 | `../`, `.git/`, absolute and quoted or non-ASCII paths refused, nothing written outside | M | |
| T367 | Refused: version other than the argument, not newer, malformed or unchanged hash, signature of another version, changed old signature | M | |
| T368 | Defconfig change in a point release refused; in a series, any line that is not a config line refused | M | |
| T369 | Empty, truncated or not applicable patch refused. Working tree, index and HEAD never change | M | |

### Sign: `commit-kernel-update.sh`

| ID | Level | Asserts | Pri |
|---|---|---|---|
| T370 | Unit | One commit, parent = HEAD, tree = checked tree, good bot signature, not SHA-1; the bundle holds only it | M |
| T371 | Unit | Refused patch: gpg never called (logging wrapper), no bundle | M |
| T372 | Unit | Key missing, empty, readable by others, garbage, public only or with a passphrase: refused without hanging | M |
| T373 | Unit | Key marker in no output or file; temporary key directory removed on success and failure; caller's `GNUPGHOME` untouched | M |
| T374 | Unit | Caller's branches, tree and git configuration unchanged; repository hooks do not run | S |
| T375 | Integration, `tests/integration/bot-key-authentication.bats` | Real `guix git authenticate` on a throwaway channel: every row of the authentication table | M |
| T376 | Unit | English message `chore: update the kernel to V`; fixed bot identity | S |

T370-T374 and T376 go in `tests/unit/commit-kernel-update.bats`.

### Advance: unit, `tests/unit/advance-channel.bats` (local bare repository)

| ID | Asserts | Pri |
|---|---|---|
| T377 | Fast-forward: remote `master` is COMMIT; no other branch or tag changes | M |
| T378 | Another commit reached `master` first: exit 4, remote unchanged, no force option in the git log | M |
| T379 | `master` already is COMMIT: exit 0 (a repeated job) | M |
| T380 | Damaged bundle, commit not in it, or COMMIT's only parent is not remote `master`: refused | M |
| T381 | Remote unreachable: exit 1, not 4, with a time limit | S |

### Report: unit, `tests/unit/report-kernel-update.bats`

Uses its own `gh` wrapper that adds `issue close` and authors, so the shared stub stays unchanged.

| ID | Asserts | Pri | Why |
|---|---|---|---|
| T382 | New failure: one issue with version, step and run URL | M | |
| T383 | Same version again, at the same or another step: no second issue. A closed one does not suppress | M | Section 6, point 3 |
| T384 | Lost options: one issue per series, listing them; 7.4.2 after 7.4.1 opens none | M | Otherwise one issue per release |
| T385 | `ended` or `unlisted` is stated in the issue | M | Spec |
| T386 | `resolved V` closes issues for V and older, compared numerically. 7.3.12 taken leaves the 7.4 issue open | M | |
| T387 | An issue with the same title by another user neither suppresses nor is closed | M | Anyone can open issues in a public repository |
| T388 | `gh` fails on list, create or close: exit 1 | M | A lost report is silence |
| T389 | Check failure without a version: one issue, closed by the next `resolved`. Finds an issue beyond the first 30. Malformed arguments refused | M | |

### Prepare: unit, `tests/unit/prepare-kernel-update.bats` (after the merge of the slices)

| ID | Asserts | Pri |
|---|---|---|
| T390 | Point release: the patch passes the real `check-kernel-update.sh` | M |
| T391 | Series blocked, point release listed: patch for the point release, without traces of the series, plus `blocked.txt` | M |
| T392 | Ended series, newer one blocked, no point release: exit 3, no patch, `blocked.txt` | M |
| T393 | Loss accepted: series patch; the point release is not prepared | M |
| T394 | `update-linux.sh` fails: exit 1, no `update.patch`, also when an earlier candidate left files | M |
| T395 | The checkout is unchanged in every case | M |

T394 holds under any answer to question 3: a failed download never yields a patch for that candidate.

### Level A without KVM

| ID | Level | Asserts | Pri |
|---|---|---|---|
| T396 | Unit, `tests/unit/vm-a-accel.bats` | `tcg`: QEMU gets `-accel tcg -cpu max`, no KVM option; no KVM device needed | M |
| T397 | Unit | Default arguments unchanged; missing KVM is still exit 2 | M |
| T398 | Unit | Any other value: exit 2 | S |
| T399 | GitHub-only | Full level A on a runner: time, result per check, `-march=znver2` kernel if available. Settles D6 | M |

## 4. Stage 2 cases (outline; depends on the final interfaces)

Proposed: `kernel-update.yml`, jobs `plan`, `prepare`, `commit`, `test`, `build`, `confirm`, `publish`, `advance`, `report`. T400-T408 are unit: static checks, or a step run in the existing sandbox.

| ID | Asserts | Pri |
|---|---|---|
| T400 | Rule checker, with fixtures. `contents: write` only in `advance`; bot key only in one step of `commit` with environment `channel-updates`; substitute key only in `publish`; `issues: write` only in `report`; no job has two secrets, or a secret and `contents: write`. Every other place still fails | M |
| T401 | `commit-kernel-update.sh` and `advance-channel.sh` appear only in their own job. Today's `no_publish` rule reads only `run:` text and misses a push inside a script | M |
| T402 | Triggers are exactly schedule and manual; runs only on `master`; pause variable honored; constant concurrency group, no cancelling | M |
| T403 | Order `plan`, `prepare`, `commit`, then `test`/`build`/`confirm`, `publish`, `advance`. `advance` needs all of them; only `report` may run after a failure; no `continue-on-error` | M |
| T404 | `plan` fixes one base commit; every later job uses that base and the commit id from `commit`, never a moving branch | M |
| T405 | Jobs with a secret never run `verify.sh`, `guix build` or `update-linux.sh`. Jobs that build have no secret and do not keep the checkout token | M |
| T406 | Key step of `commit`: private file, unset variable, deleted in the same step, outside uploads (as T178) | M |
| T407 | `publish` authenticates the commit before the key step and passes the confirmed hash. `advance` pushes only after the live site serves the narinfo of this kernel's path, with a time limit; otherwise no push | M |
| T408 | `report` names the failed job, handles a cancelled one, reports a blocked series even when the point release succeeded, stays silent when paused, and resolves after success or nothing new | M |
| T409 | GitHub-only: dry run to `confirm`; whole point release; forced failure leaves `master` alone and opens one issue; another branch gets no secret; pause; skip; a push to `master` during a run; branch rules allow the token's push | M |

**Watch:** GitHub keeps one waiting job per concurrency group and cancels an older waiting one. `publish` shares `kernel-substitute-site` with `kernel-build`, so it can be cancelled while waiting. `advance` must then not run (T403, T408).

**Existing files changed in stage 2:** `tests/fixtures/workflows/lib.bash`, `tests/unit/workflows.bats` (CI-T50 to T52, T70, T167 name `kernel-watch`), `docs/ci.md`, `docs/substitutes.md`, `CLAUDE.md`, `.guix-authorizations` and `keyring` (maintainer). Removed: `kernel-watch.yml`, its script, tests and fixtures. Fixtures that use the name `kernel-watch` need another one.

## 5. Slices (stage 1)

| Slice | IDs | Files owned | External resources |
|---|---|---|---|
| S1 | T330-T344 | `scripts/pick-kernel-update.sh`, `ci/skipped-kernel-versions.txt`, its test, `tests/fixtures/kernel-update/releases/**` | None |
| S2 | T345-T352 | `scripts/update-linux.sh` (existing), `tests/unit/update-linux-to.bats` | None |
| S3 | T353-T359, T361-T376 | `compare-kernel-options.sh`, `check-kernel-update.sh`, `commit-kernel-update.sh`, `ci/accepted-lost-options.txt`, their tests, `tests/fixtures/kernel-update/{options,patches}/**` | None |
| S4 | T377-T389, T396-T398 | `advance-channel.sh`, `report-kernel-update.sh`, `scripts/vm/run-level-a.sh` (existing), their tests, `tests/fixtures/kernel-update/gh/**` | None |
| SJ | T360, T390-T395 | `prepare-kernel-update.sh`, its test, `tests/integration/kernel-option-losses.bats` | Two kernel tarballs; not beside other slow tests |

- There is no S0. T399 is by hand.
- The only existing files changed are `update-linux.sh` and `run-level-a.sh`.
- `feat/clang-full-lto-znver2` edits `update-linux.sh` (`LLVM=1`, tool check) and its `make` fixture. Expect a small conflict in the script; do not edit that fixture here.

## 6. Interpretations I fixed (correct them if wrong)

1. Among newer series, one with a point release wins over a newer x.y without one, even if the packaged series has ended.
2. Both list files must exist. The pause is a repository variable, not a file.
3. Closing an issue by hand does not silence it. Skipping is done in the file, as the spec's migration text says.
4. A blocked series has one issue per series, not per version.

## 7. Out of scope

| Not tested | Why |
|---|---|
| Someone who controls the GitHub account | D2 accepts it |
| Malicious code in a signed release | Accepted risk |
| A releases.json frozen at an old state | Indistinguishable from "nothing new" |
| Tarball announced before it is on the mirror | The run fails and the next one retries |
| Level B under emulation | D6 covers level A only |

## 8. Decisions on the plan's questions

1. **Options that stop a series change:** those that our defconfig sets to `y` or `m`. `compare-kernel-options.sh` takes a fourth argument, the defconfig before the update. A lost option that it does not set is printed as `other CONFIG_X gone|off` and does not change the exit status. T353 to T358 use it; one more case checks that an `other` loss exits 0 and that a defconfig without options is exit 1.
2. **`VME_BUS` is accepted** with the two Binder options: it is a bus of industrial computers, which this laptop does not have. T359 expects exactly these three.
3. **A new series that fails does not hold back fixes.** `report-kernel-update.sh failed` prints, one per line, the versions with an open `linux VERSION update stopped` issue opened by the workflow. `pick-kernel-update.sh` gets them in `KERNEL_UPDATE_FAILED_VERSIONS` (separated by white space; a malformed one is exit 1). If the series candidate is among them and there is a point candidate, only the point candidate is printed. If there is none, the series is tried again. Added to T333 and T389; the job `plan` needs `issues: read` (T400).
4. **One more case in SJ:** a commit made by `commit-kernel-update.sh` itself passes a real `guix git authenticate` on a throwaway channel that authorizes the key (integration, must). T375 makes its commits with plain git. It is `T375b`.
