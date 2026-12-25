The checked facts are in
`openspec/changes/publish-kernel-updates-automatically/test-plan.md`.

# Change 2: publish-kernels-for-current-guix (CI-T410 to CI-T449)

## 1. Stages

| Stage | Content | Tasks |
|---|---|---|
| 1, now | The script that resolves and wraps the newest Guix; the measurement | 1.1, part of 3.1 |
| 2, after both dependencies | Expected path per Guix, retention, workflow, docs | 2.1, 2.2, 3.x, 4.x |

Stage 1 is small on purpose. Site retention lives in `make-substitute-site.sh`, which others are editing; a separate library only for scheduling would be needless structure.

## 2. Interface (stage 1)

`scripts/newest-guix.sh OUT_DIR [COMMIT]`
- `OUT_DIR` must be absent or empty. Overrides: `NEWEST_GUIX_LOCK` (default `ci/channels.lock`).
- Without COMMIT it resolves `refs/heads/master` of the URL in the lock, once. With it, there is no network access.
- It writes three files:
  - `commit`: 40 hex digits.
  - `channels.scm`: the lock with only the commit replaced.
  - `bin/guix`: a wrapper that runs the original guix, by absolute path, as `time-machine -C channels.scm -- ARGS`.
- Stdout is the commit. Exit 0, 1 or 2; on failure nothing is left.
- The wrapper lets existing scripts run unchanged with `bin` first on PATH. `export-kernel.sh` should then record the new commit, because `guix describe` goes through it. I did not run this; T418 checks it.

## 3. Stage 1 cases: unit, `tests/unit/newest-guix.bats` (stubbed git and guix)

| ID | Asserts | Pri | Why |
|---|---|---|---|
| T410 | Exactly one `ls-remote`, for the lock's URL and `refs/heads/master`, with a time limit; a warning on stderr does not disturb it (F10) | M | |
| T411 | `channels.scm` differs from the lock only in the commit; the introduction is kept | M | The introduction is what authenticates Guix |
| T412 | COMMIT given: no network. Not 40 lowercase hex, or with a newline, quote or `$(`: exit 2 | M | It is written into Scheme code |
| T413 | Empty, malformed or several-line answer, or another ref: exit 1, nothing left | M | Untrusted input |
| T414 | Unreachable or timed out: exit 1 naming the URL | M | |
| T415 | The wrapper passes arguments intact (spaces, quotes, empty) and the exit status, never calls itself, never disables authentication | M | Spec: authenticated before use |
| T416 | Lock missing, or with no commit or several: exit 1 | S | |
| T417 | Non-empty `OUT_DIR` refused and unchanged | S | |
| T418 | **GitHub-only** (1.1): time and disk to compute the kernel's path; `describe` through the wrapper reports the new commit; record both | M | Decides whether a daily job is cheap |

## 4. Stage 2 cases (outline; depends on the final interfaces)

### Site: unit, new file `tests/unit/substitute-site-guix.bats`

| ID | Asserts | Pri |
|---|---|---|
| T420 | Description with the pinned commit: as today | M |
| T421 | Description with the resolved commit: the expected path is computed with that Guix | M |
| T422 | Any other commit: refused before the key is used | M |
| T423 | No resolved commit given: only the pinned one is accepted | M |
| T424 | Five kernels stay, the sixth drops one from index, narinfo and archives | M |
| T425 | Full site: the oldest kernel that is not current goes | M |
| T426 | A current kernel that is the oldest stays, whichever Guix publishes | M |
| T427 | Both current paths equal: listed once | M |
| T428 | A current kernel of the live site that does not verify is dropped with a warning; publishing goes on | M |
| T429 | The confirmed hash is still required for both Guix revisions | M |

T145 and the reads of `kernels[:3]` assume three kernels and must change here.

### Workflow: unit

| ID | Asserts | Pri |
|---|---|---|
| T430 | Rule checker allows the substitute key and the Pages permissions in this publish job only | M |
| T431 | The Guix commit is resolved once; every later job gets it by hash | M |
| T432 | Path published: nothing is built or published, the run is green | M |
| T433 | Path missing: build, confirm, publish, in that order, all with the resolved Guix | M |
| T434 | Site unreachable or its answer unusable: the run fails, it does not build | M |
| T435 | Failed build or confirmation: no publication | M |
| T436 | The key job never builds, and authenticates the channel first | M |
| T437 | Publication shares the group `kernel-substitute-site`, without cancelling | M |

### GitHub-only

| ID | Asserts | Pri |
|---|---|---|
| T440 | A run that finds the path published; in a throwaway branch with an older pin and no publication, one that builds | M |
| T441 | After a real change of the recipe in Guix, the laptop announces a download | M |

T419, T438, T439 and T442-T449 stay free.

## 5. Design gap to settle in design.md

D3 says the publication "knows both current paths", but `kernel-build` and `kernel-update` know only the pinned Guix. They could drop the newest Guix's kernel.

I propose that a kernel is "current" if its version is the packaged one, which is readable from its store path. The pinned path is always kept. No job then has to compute the other path. T424-T427 fit this rule.

## 6. Slices

| Slice | IDs | Files owned | External resources |
|---|---|---|---|
| Stage 1, single slice | T410-T417 | `scripts/newest-guix.sh`, its test, `tests/fixtures/newest-guix/**` | None |

- T418 is by hand.
- Stage 1 changes no existing file and can run beside every slice of change 1.
- In stage 2, change 1's workflow and this one both edit the rule checker, so do them one after the other.

## 7. Out of scope

| Not tested | Why |
|---|---|
| Guix's own authentication of its commits | Guix's code; T411 and T415 check that we keep it on |
| Guix revisions between the pinned and the newest | Excluded by the proposal |
| A Guix server that answers with an old but genuine commit | The result is a kernel for an old Guix or no build; nothing unsafe is signed |

## 8. Open questions

None for the maintainer.
