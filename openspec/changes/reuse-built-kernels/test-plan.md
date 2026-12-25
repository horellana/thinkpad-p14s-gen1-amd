# Test plan: four parallel changes

I read the four changes, the two later designs, the code and its tests. Local experiments are in section E.

**Corrections to the designs** (update each `design.md`):

| # | Finding | Consequence |
|---|---|---|
| 1 | The daemon refuses a client's `file://` URL: `unsafe or invalid URI`. | reuse D2 uses its fallback, an HTTP server on 127.0.0.1. |
| 2 | `guix build STORE-PATH` exits **0** when no substitute exists. | Never infer a download from its exit status. A small helper asks the daemon whether the item is valid. |
| 3 | With the site in the URL list of the real build, a download that breaks halfway fails the build unless `--fallback` is given (`nix/libstore/build.cc`). `GUIX_BUILD_OPTIONS` splits on spaces, so it cannot carry several URLs. | reuse D1 changes. A step before `verify.sh` asks the site for **this one store path** and never builds. `verify.sh` then runs as today with the official servers only. The site is never asked for any other package, and the source is known without parsing Guix output (task 2.2). |


# A. Shared slice S0 (merge first)

Tests and docs only.

| File | Edit |
|---|---|
| `tests/fixtures/workflows/lib.bash` | `wf_rule_permissions_jobs` also allows `actions: read` on (`ci.yml`, `authenticate`) and (`kernel-build.yml`, `confirm`). Update its comments. |
| `tests/fixtures/workflows/lookup/good.yml` | New. One job with `contents: read` and `actions: read`. Tests derive variants with `yq` at run time. The new directory is outside the globs and counts of CI-T47 and CI-T166. |
| `tests/unit/workflows-lookup.bats` | New: CI-T280 to T283. |
| `docs/ci.md` | Only the first paragraph of "Workflows": add the `actions: read` exception. |

| ID | Level | Pri | Asserts | Why |
|---|---|---|---|---|
| CI-T280 | Unit | must | `actions: read` passes for the two (file, job) pairs, and `wf_check_all` is clean | Both changes need it |
| CI-T281 | Unit | must | It fails, naming workflow and job, for: `authenticate` in `kernel-build.yml`; `confirm` in `ci.yml`; `build`, `publish` and `unit`; any other file | The exception is per pair |
| CI-T282 | Unit | must | `actions: write`, `contents: write`, `pages: write` and `id-token: write` fail on both allowed jobs | No widening |
| CI-T283 | Unit | must | Top-level `actions: read` fails in both files | Least privilege |

T281 to T283 pass today. Their author must show them failing against an over-broad rule.


# B1. reuse-built-kernels

## Interfaces

**`scripts/reuse-kernel.sh`**. Results go to stdout as `name=value` lines, everything else to stderr.

| Call | stdout | Exit |
|---|---|---|
| `published SITE_URL` | `store_path=`, `store_hash=` (32 characters), `source=downloaded\|compiled` | 0, also on any doubt. 1 on usage error or if the store path cannot be computed |
| `stored DIR` | `source=reused\|compiled` | 0, also on any doubt. 1 on usage error |
| `report STORE_PATH SOURCE` | Appends one line to `$GITHUB_STEP_SUMMARY` (stdout if unset) with the path and `compiled`, `downloaded from the site` or `reused from an earlier run`. An empty or unknown SOURCE means compiled | 0 |

- `compiled` means "nothing obtained, the build stage will compile".
- The store path comes from `scripts/lib/expected-kernel.scm`. `SUBSTITUTE_EXPECTED_PATH` replaces it (tests only). `SUBSTITUTE_PUBLIC_KEY` defaults to `keys/substitutes.pub`.
- Authorizing is `sudo "$(command -v guix)" archive --authorize <KEY`, because sudo's PATH lacks Guix.
- `published`: compute the path, authorize, fetch under `timeout 900`.
- `stored`:
  1. Copy DIR to a private directory and compare `store_path`.
  2. Create the key pair.
  3. Run `make-substitute-site.sh COPY KEY SITE file://EMPTY_DIR`.
  4. **Only then** authorize the temporary key, serve, fetch, stop the server and delete everything.
- `stored` must already set `SUBSTITUTE_CONFIRMED_HASH` to the description's `nar_hash` and `SUBSTITUTE_PUBLIC_KEY` to the temporary key. The first has no effect until confirm merges and is required afterwards.

**Helpers**, all run with `guix repl --`:

| Helper | Contract |
|---|---|
| `scripts/lib/fetch-item.scm URL ITEM` | `set-build-options` with only that URL, `build-things` on the item. Exit 0 only if `valid-path?` holds afterwards. Never compiles |
| `scripts/lib/key-pair.scm DIR` | Writes `key.sec` and `key.pub`, mode 600 |
| `scripts/lib/serve-directory.scm DIR PORT_FILE` | Loopback, system-chosen port, `PORT_FILE` written once listening |

**`kernel-build.yml`, job `build`**, in this order:

| Step (id) | Condition | Content |
|---|---|---|
| checkout, Install Guix | none | Unchanged |
| `published` | none | `scripts/reuse-kernel.sh published https://horellana.github.io/thinkpad-p14s-gen1-amd >>"$GITHUB_OUTPUT"` |
| `cache` | `github.event_name == 'pull_request' && steps.published.outputs.source != 'downloaded'` | `actions/cache/restore`, `continue-on-error: true` |
| `stored` | `github.event_name == 'pull_request' && steps.cache.outputs.cache-hit == 'true'` | `scripts/reuse-kernel.sh stored "$RUNNER_TEMP/stored-kernel" >>"$GITHUB_OUTPUT"`, `continue-on-error: true` |
| build and check, Export | none | Unchanged |
| report | none | SOURCE is `${{ steps.stored.outputs.source \|\| steps.published.outputs.source }}`, passed through `env:` |
| copy, then save | `github.event_name == 'pull_request' && steps.published.outputs.source != 'downloaded' && steps.cache.outputs.cache-hit != 'true'` | Copy `$RUNNER_TEMP/kernel` to `$RUNNER_TEMP/stored-kernel`, then `actions/cache/save`. Both `continue-on-error: true` |
| uploads | unchanged | Unchanged |

- Key: `kernel-v1-${{ steps.published.outputs.store_hash }}`, no `restore-keys`. Path: `${{ runner.temp }}/stored-kernel`, the same string in both steps. Change `v1` if the format of `kernel.json` changes.
- Use the `restore` and `save` sub-actions, never plain `actions/cache`, whose save runs after the job. The latest release today is v6.1.0, `55cc8345863c7cc4c66a329aec7e433d2d1c52a9`.

## Files owned

- `scripts/reuse-kernel.sh` and the three helpers
- `tests/unit/reuse-kernel.bats`, `tests/unit/workflows-reuse.bats`, `tests/integration/reuse-kernel.bats`, `tests/fixtures/reuse-kernel/**`
- `build` job and one path filter line of `kernel-build.yml`
- A new subsection at the **end** of "Kernel build" in `docs/ci.md`

Existing tests modified: none.

## Cases

Unit tests run the script in a copied tree, with stubs for `guix`, `sudo` and `make-substitute-site.sh`.

| ID | Level | Pri | Asserts | Why |
|---|---|---|---|---|
| CI-T200 | Unit | must | `published` with a working fetch prints exactly the three lines, `downloaded`. It authorizes the repository key first and fetches only this path from only this URL | Contract |
| CI-T201 | Unit | must | Fetch fails, or is killed by the timeout: `compiled`, exit 0 | Doubt compiles |
| CI-T202 | Unit | must | Authorization fails: `compiled`, exit 0, no fetch | Doubt compiles |
| CI-T203 | Unit | must | The path helper fails, or prints nothing, two lines or another package: exit 1, no output line, nothing authorized | Otherwise the cache key would lack the hash |
| CI-T204 | Unit | should | Wrong mode, argument count or URL scheme: exit 1, nothing called | Input check |
| CI-T205 | Unit | must | No mode runs `guix build` or writes `GITHUB_ENV` | The site stays limited to one item |
| CI-T206 | Unit | must | `stored` with a good kernel: site made, temporary key authorized, served, fetched, `reused` | Contract |
| CI-T207 | Unit | must | DIR missing, empty, or lacking either file: `compiled`, exit 0, nothing authorized | Empty cache |
| CI-T208 | Unit | must | Site script refuses (damaged archive): `compiled`, nothing authorized, no server | Damaged cache |
| CI-T209 | Unit | must | Description of another store path, or not JSON: `compiled`, no key pair created | Wrong cache |
| CI-T210 | Unit | must | Server never starts, or fetch fails: `compiled`, and no server process is left | No hang |
| CI-T211 | Unit | must | The site script gets the temporary public key and `SUBSTITUTE_CONFIRMED_HASH` equal to the description's `nar_hash`. The repository key is not authorized in this mode. The secret key is mode 600 and gone afterwards | Key separation; keeps working after confirm |
| CI-T212 | Unit | should | DIR is unchanged and no temporary directory is left, on success and failure | Cleanup |
| CI-T213 | Unit | must | `report` writes the right text and path for the three sources; empty or unknown gives compiled | Spec: runs report the source |
| CI-T215 | Integration | must | A small exported item goes through `stored` with the real helpers and signer and is restored identical | Real nar, key and HTTP. A `sudo` wrapper sets a private `GUIX_CONFIGURATION_DIRECTORY`; a `guix` wrapper replaces only `fetch-item.scm`, by `guix substitute` |
| CI-T216 | Integration | must | Correct archive checksum but false `nar_hash`: `compiled`, nothing restored | Needs the real signer |
| CI-T217 | Integration | must | Real daemon, `fetch-item.scm`: a made-up path exits nonzero, the local server logs that path's narinfo and no other narinfo, nothing is built. An item already in the store exits 0 | Proves an unprivileged client's URL is used |
| CI-T218 | Integration | should | `serve-directory.scm` listens on 127.0.0.1 only and answers 404 to `..` paths | Small network surface |
| CI-T219 | Unit (workflow) | must | Step order as in the table, all after Install Guix | Checks run on a reused kernel too |
| CI-T220 | Unit (workflow) | must | In all workflows, `actions/cache*` appears only in `build` of `kernel-build.yml`. Only `/restore` and `/save`. Each `if` starts with `github.event_name == 'pull_request' && ` and has no `\|\|`. The checker rejects samples with no `if`, `\|\|`, plain `actions/cache`, and a cache step in `publish` | **Nothing a pull request writes is signed** |
| CI-T221 | Unit (workflow) | must | Restore and save have identical `path` and `key`. The key is exactly the one above. No `restore-keys` | A partial match would be another kernel |
| CI-T222 | Unit (workflow) | must | Copy and save come after verify and export, without `always()` or `failure()` | An unchecked kernel is never stored |
| CI-T223 | Unit (workflow) | must | Only `build` calls `reuse-kernel.sh`. `ci/setup-guix.sh` names no `substitutes.pub`. No workflow other than `kernel-build.yml` names that key or the site as a substitute server | The site's key is trusted in one job |
| CI-T224 | Unit (workflow) | should | The copy step, run in the sandbox, puts the exported files at the saved path | Paths agree |
| CI-T225 | Unit (workflow) | must | `scripts/reuse-kernel.sh` starts the workflow, for both events | Path filter |
| CI-T226 | Unit (workflow) | must | Cache, `stored`, copy and save steps have `continue-on-error: true`. Verify and export do not | A bad cache never fails a run |
| CI-T230 | GitHub-only | must | Pull request whose kernel is published: `downloaded`, `post-build` passes, no compilation | First real daemon download with the key authorized |
| CI-T231 | GitHub-only | must | Manual run on `master`: downloaded and republished with the same narinfo. Record the time | Task 2.3 |
| CI-T232 | GitHub-only | must | Pull request with a **new** kernel: a second push gives `reused`. Record the time | Real cache |
| CI-T233 | GitHub-only | must | That kernel merged: `master` compiles it | The cache does not cross |

**Not tested:** GitHub's cache isolation between pull requests (GitHub's guarantee; T220 does not depend on it for signing); eviction; an item already in the store before the job (impossible on a fresh runner). A damaged cache entry is not replaced, so that pull request compiles on each run until eviction: accepted.


# C. Ownership and merge order

| Shared file | reuse | confirm | index | Overlap |
|---|---|---|---|---|
| `kernel-build.yml`, both filter lists | Insert after `scripts/verify.sh` | Insert after `scripts/make-substitute-site.sh` | none | Four lines apart |
| `kernel-build.yml`, jobs | Between Install Guix and the build; between Export and Upload the kernel | New job before `publish:`, its `needs`, key step `env` | none | None |
| `make-substitute-site.sh`, header | none | Paragraph on `SUBSTITUTE_*` | File list | Apart |
| `make-substitute-site.sh`, body | Only calls it | After description validation | `cleanup`, `keep_previous`, end | Apart |
| `common.bash` | none | `ss_run_script` | `ss_assert_site` | Different functions |
| `docs/ci.md` | End of "Kernel build" | `confirm`, `publish` bullets | none | skip edits only the `ci.yml` bullet |
| `docs/substitutes.md` | none | "What you trust" | "The site holds" | Apart |

- `workflows.bats`, `tests/stubs/gh` and `manifest.scm` are not touched.
- `CLAUDE.md` (script list) is edited once, after the merge.
- **Order:** S0; all branches start from it; then **reuse, confirm, index**, and skip at any point. Run unit and integration after each merge.

## Slices

| Slice | Plan IDs | Files | External resources |
|---|---|---|---|
| S0 | T280-T283 | Section A | None |
| S1 reuse | T200-T213, T215-T226 | B1 | Daemon, system-chosen loopback ports |
| S2 confirm | T240-T267 | B2 | Same |
| S3 skip | T284-T294 | B3 | None |
| S4 index | T300-T315 | B4 | None |
| SJ | T235-T239 | Section D | Daemon, loopback ports |
| By hand | T230-T233, T275-T276, T297-T298, T320-T321 | Result documents | GitHub |

S1 and S2 may run together: ports are chosen by the system and the store items are tiny.


# D. After the merge (SJ)

New files: `tests/integration/kernel-publication-chain.bats` and `tests/unit/workflows-kernel-chain.bats`. Store these cases with `reuse-built-kernels`.

| ID | Level | Pri | Asserts | Why |
|---|---|---|---|---|
| CI-T235 | Integration | must | A small item is exported and offered by `stored` with the **real** merged site script: `reused` | The required hash and the page must not turn every reuse into a compilation |
| CI-T236 | Integration | must | Publish an item; `confirm-kernel.sh` finds it on the served site; publish again with that hash and the first site as live site: all files byte for byte equal | "Downloaded, confirmed from the site, republished unchanged" |
| CI-T237 | Integration | must | Same store path, another content, against that site: exit 3 and empty output; the site script with an empty hash then refuses | End-to-end refusal |
| CI-T238 | Unit (workflow) | must | Jobs run `build`, `confirm`, `publish`. Neither `confirm` nor `publish` uses a cache, `reuse-kernel.sh` or an artifact other than `kernel`. One step holds the key | Safety properties of the merged file |
| CI-T239 | Unit | must | All unit and integration suites pass on the merged tree, including CI-T76 and T160 to T192 | Regression |


# E. Facts

**Checked now on this laptop** (daemon da72b1c)

| Fact | Result |
|---|---|
| Daemon and `file://` from a client | Refused, daemon error, exit 1. The same check is in the source of the CI pin b79e740 |
| Unprivileged client's substitute URL | Honored: my loopback server received the narinfo request |
| `guix build` of an absent store path | Exit **0** without a substitute |
| Prototype of `fetch-item.scm` | Exit 1 for an absent item and for one signed by an unauthorized key, 0 for a present one |
| `guix archive --authorize` as a normal user with a private `GUIX_CONFIGURATION_DIRECTORY` | Works |
| `guix substitute` with a private ACL over loopback HTTP | Restores the item |
| Live site | Lists `8z3q2lida9f87xhh2bkdh8xqxfq089c6`, the path this commit yields |
| GitHub API | `head_sha` of a pull request run is the PR head; `path` is `.github/workflows/<file>`; the `kernel` artifact is listed with `expired` |
| Current suites | The unit files that touch these scripts and workflows, and the two substitute integration files, ran; the tail I kept shows only passes |

**Check on a runner**

Added after the final review, unit tests of the workflow and of `report`:

| ID | Case |
|---|---|
| CI-T278 | The report step also runs after a failed step, but not without the kernel's store path |
| CI-T279 | A run whose compilation failed does not report the kernel as compiled |

| Fact | When |
|---|---|
| The daemon downloads from the live site once the key is authorized. Not testable here without changing `/etc/guix` | reuse's own pull request (T230): its kernel is already published |
| It downloads from 127.0.0.1 with a temporary key | T232, which needs a **new** kernel version |
| `gh run download` works with only `actions: read` | T275 |
| Cache save and restore with a pull request's token | T232 |


# F. Open questions

None. Stated assumptions:

1. The site is asked for one store path in a separate step, instead of being added to the build's URL list as D1 says. It is stricter, and it removes the failed-download problem.
2. If `master` downloads the kernel and the site then stops answering, the pull request's artifact may be a copy of the same published kernel. Accepted: that content was already signed.
3. The run lookup exists twice (skip and confirm), about 15 lines each, to keep the branches independent. It can be merged later.
