# Test plan: build-kernel-in-ci (tasks 2.1, 2.2, 3.1 to 3.5)

The plan is based on reading the change, the code and tests around it, and Guix's source: the installed 732d2f3, plus spot checks of the CI pin b79e740.

## 1. Context

**Test levels**
- **Unit:** `guix shell --pure -m manifest.scm -- bats -r tests/unit`. There is no real `guix` in it, so no Guix module is available. `zstd` is not in `manifest.scm`.
- **Integration:** `guix shell -m manifest.scm -- bats -r tests/integration --filter-tags '!slow'`. It has the real `guix` and daemon, offline. It also runs in the CI `integration` job, with the pinned Guix.

**IDs:** the highest in use on any branch is CI-T121. New cases start at **CI-T122**.

**Existing tests that already cover part of this**
- T69 runs shellcheck on `scripts/*.sh`.
- T71 requires ASCII everywhere under `scripts/`, including `.scm`.
- The bare-`grep` check covers `scripts/`.
- CI-T76 requires that every script a workflow runs exists and is executable.
- CI-T20 to T23 cover `authenticate-channel.sh`.
- CI-T47 to T61 prove the rule checker.
- CI-T62 names three workflows by hand, so a new workflow escapes the rules until that changes (T167).

**Facts from Guix's source that shape the plan**
- **`guix archive --export` is the wrong tool.** It wraps the nar in the export format and signs it with the daemon's key. The export must write a plain nar with `(guix serialization) write-file`.
- **The real substituter can be tested safely.** `guix substitute --substitute` is the program the daemon calls.
  - `GUIX_CONFIGURATION_DIRECTORY` points it at a private ACL.
  - `_NIX_OPTIONS="substitute-urls=http://127.0.0.1:PORT"` sets the URL, and `XDG_CACHE_HOME` sets the cache.
  - It reads `substitute STORE-PATH DEST` on stdin, replies on fd 4 and restores into any directory.
  - It therefore needs no root, `/etc/guix`, store write or daemon. Both variables also exist in b79e740. I read this but did not run it.
- **`file://` substitute URLs are refused** when authentication is on, so integration needs a small HTTP server. Guile's `(web server)` through `guix repl` is enough. Python is not in the manifest.
- `guix repl` and `guix describe` work with a private `HOME` (I ran both on this machine).

## 2. Interfaces

### `scripts/export-kernel.sh OUTDIR [STORE-ITEM]`
- `OUTDIR` must be absent or empty, as in `ci/build-image.sh`.
- Without `STORE-ITEM` it finds the kernel with `guix build --dry-run -L "$repo/channel" linux-thinkpad-p14s-gen1-amd`. It fails if the kernel is not built and never builds. `STORE-ITEM` exists so that integration can export something small.
- It writes exactly `kernel.nar.zst` and `kernel.json`. Exit 0 on success. Otherwise nonzero, a message on stderr, and neither file left behind.
- Its Guix work goes through one owned helper, which is what unit tests stub: `guix repl -- scripts/lib/export-nar.scm STORE-ITEM ARCHIVE`. The helper writes the archive and prints `{"nar_hash","nar_size","references"}`.

`kernel.json`:

| Field | Value |
|---|---|
| `commit` | 40 hex, `git rev-parse HEAD` of the repository |
| `guix_commit` | 40 hex, the `guix` channel in `guix describe -f json` |
| `store_path` | full path |
| `nar_hash` | `sha256:<nix-base32>`, same form as `NarHash` |
| `nar_size` | integer |
| `archive_sha256` | 64 hex, of the compressed file |
| `archive_size` | integer, of the compressed file |
| `references` | array of full store paths, `[]` for the kernel |

There are two hash pairs because `archive_*` can be checked with `sha256sum` before the key is touched, while `nar_*` is what gets signed. The file needs no schema number: only the same commit, in the same run, reads it.

### `scripts/make-substitute-site.sh ARTIFACT_DIR KEY_FILE OUT_DIR SITE_URL`
- `SITE_URL` is the live site. Unit tests pass `file://`.
- The only override is `SUBSTITUTE_PUBLIC_KEY`, default `keys/substitutes.pub`. Task 4.1 creates that file, so no test may need it.
- `OUT_DIR` must be absent or empty, and is complete or absent afterwards.
- Exit 0 even when previous kernels cannot be read (warning on stderr). Nonzero on any refusal.
- Helper, stubbed in unit tests: `guix repl -- scripts/lib/substitute-narinfo.scm sign KEY_FILE PUBLIC_KEY DESCRIPTION ARCHIVE URL` prints the narinfo. `... verify PUBLIC_KEY NARINFO` answers by exit status.
- `sign` recomputes the nar hash and size from the archive, and verifies its own signature against the public key.

Site layout:
- `nix-cache-info`
- `<32-character hash>.narinfo`
- `nar/<archive sha256>.nar.zst`. Naming it by content means a cached narinfo never points at different bytes, and a download can be checked without decompressing. Tests of the Guix side follow the narinfo's `URL:` field.
- `kernels.json`: `{"schema":1,"kernels":["<32-character hash>", ...]}`, newest first.

### Choices the design does not state
- **`kernels.json` is new.** A static site cannot be listed and narinfos carry no date, so "the last three" needs an index. It outlives the process, so it has a schema number. An unknown schema counts as unreadable.
- **Only the kernel package may be signed.** `store_path` must be `/gnu/store/<hash>-linux-thinkpad-p14s-gen1-amd-<version>`. A compromised build job then cannot get another package signed.
- **Previous kernels are copied unchanged, never re-signed.** One that does not verify with the current public key is dropped, so old-key kernels leave the site at the first publish after a rotation.
- **One bad previous kernel drops only itself.** An unreadable index drops them all (D4).

### `kernel-build.yml` names the tests rely on
- Jobs `build` and `publish`; artifact `kernel`; secret `SUBSTITUTE_SIGNING_KEY`; environment `substitutes`.
- `publish` has exactly `if: github.ref == 'refs/heads/master'`. Pull requests have `refs/pull/N/merge`, so this covers pushes and manual runs on `master`.

## 3. Cases

M = must, S = should.

### Export: unit, `tests/unit/export-kernel.bats` (stubbed `guix`)

Use a store item that exists inside `guix shell`, such as bash's.

| ID | Case | Pri | Why this level |
|---|---|---|---|
| T122 | Success writes exactly the two files. Every field is present and typed; `archive_*` match the real file; `nar_*` and `references` come from the helper | M | Assembly in bash |
| T123 | Without `STORE-ITEM`: dry-run with an absolute `-L`, and no `guix build` without `--dry-run` in the log | M | Argument contract |
| T124 | Kernel not built ("would be built", or path absent): nonzero, says so, helper not called, no files | M | Decision |
| T125 | Helper fails after writing part of the archive: nonzero, no files left | M | Failure injection |
| T126 | Helper exits 0 with empty or non-JSON metadata, or an empty archive: nonzero, no files | S | Same |
| T127 | Commit or Guix revision cannot be read (two sub-cases): nonzero, no files | M | Same |
| T128 | Non-empty `OUTDIR` refused and unchanged | S | Same |
| T129 | Wrong argument count, or `STORE-ITEM` that is not a top-level store item: usage error, nothing called | S | Input check |

### Export: integration, `tests/integration/export-kernel.bats` (daemon)

| ID | Case | Pri | Why this level |
|---|---|---|---|
| T130 | A small item added to the store (file, executable, symlink) is exported. The archive decompresses to a plain nar that restores to an identical tree. `nar_hash` equals `guix hash -S nar`, `nar_size` is the nar's size, `references` is `[]` | M | Real nar and zstd |
| T131 | An item that refers to another lists that path in `references` | M | Real store metadata |

### Site: unit, `tests/unit/make-substitute-site.bats` (stubbed `guix`, live site over `file://`)

| ID | Case | Pri | Why this level |
|---|---|---|---|
| T132 | First kernel: exact layout, archive bytes unchanged, one-entry index, `StoreDir: /gnu/store` in `nix-cache-info` | M | File layout |
| T133 | Under `umask 077` the site still has directories 755 and files 644 (the key step sets that umask, and Pages needs readable files) | M | File modes |
| T134 | Archive with a flipped byte, truncated, or with a wrong `archive_size`: nonzero, no `OUT_DIR`, `sign` never called | M | Pure check |
| T135 | Description missing, not JSON, lacking a field, or with malformed values (including `../` in `store_path`): refused as in T134 | M | Input check |
| T136 | `store_path` of another package: refused as in T134 | M | Limits what the key signs |
| T137 | Key file missing or empty (an unset secret is empty): refused | M | Pure check |
| T138 | Key modes 640, 604 and 644 refused; 600 and 400 accepted | M | Pure check |
| T139 | Public key missing: refused, naming the file | S | Pure check |
| T140 | `sign` fails after partial output: nonzero, no `OUT_DIR` | M | Failure injection |
| T141 | A marker in the key file appears in no output, site file or logged command line, on success and on refusal | M | Observable without Guix |
| T142 | Non-empty `OUT_DIR` refused and unchanged; wrong argument count refused | S | Input check |
| T143 | No index on the live site, and live site timing out: exit 0, warning, only the new kernel | M | curl wrapper simulates it |
| T144 | One and two previous kernels are kept byte for byte, new one first, and `sign` runs once | M | Retention logic |
| T145 | With three previous kernels the oldest disappears from index, narinfo and archives | M | Boundary |
| T146 | Same store path again: listed once, first, with the new narinfo; the others stay; no unreferenced archive | M | Idempotency |
| T147 | Index that is HTML, has an unknown schema, or holds names like `../x`: only the new kernel, no such name requested, nothing written outside `OUT_DIR` | M | Untrusted input |
| T148 | One previous kernel is bad (narinfo missing or rejected by `verify`, archive missing or truncated, `URL:` absolute or outside `nar/`): it alone is dropped, with a warning | M | Per-item decision |
| T149 | Every curl call has `--connect-timeout` and `--max-time` | S | Visible in the stub log |

### Site: integration, `tests/integration/substitute-site.bats`

Uses throwaway keys, a private ACL, and an HTTP server on 127.0.0.1 with a port chosen by the system. The artifact is built by the fixture with Guix's own `write-file`, from a temporary directory and a made-up store path. It needs neither the daemon nor `export-kernel.sh`.

| ID | Case | Pri | Why this level |
|---|---|---|---|
| T150 | Authorized key: `guix substitute` replies `success` and restores an identical tree | M | Guix is the judge of the format |
| T151 | Another key authorized: refused, archive never requested, no destination | M | Real ACL |
| T152 | `NarHash` or `References` changed in the narinfo: refused, no destination | M | Real signature |
| T153 | Archive replaced by another valid one gives `hash-mismatch`; one corrupted byte gives no `success`. No destination in either | M | Real hash check |
| T154 | Malformed key (garbage, truncated, a public key): nonzero, no `OUT_DIR`, and its content is not echoed by Guile's error | M | Needs the real parser |
| T155 | Private key that does not match the public key: refused | M | Otherwise the laptop rejects every kernel while CI stays green |
| T156 | `archive_*` correct but `nar_hash` or `nar_size` wrong: refused | M | Needs a real nar |
| T157 | Publish A, then B with A's site as the live site: Guix restores both. With A signed by another key, A is dropped | M | Real `verify` |
| T158 | `references` appear in the signed `References` field as base names | S | Narinfo format |
| T159 | The real key's secret value is in no output or site file | M | T141 stubs the signer |

### Rule checker: unit, `tests/unit/workflows.bats`

New fixtures go in `tests/fixtures/workflows/publish/`. CI-T47 requires every `*.yml` directly in `workflows/` to be within 6 lines of `good.yml`.

| ID | Case | Pri |
|---|---|---|
| T160 | `publish/good.yml` passes every rule as `kernel-build.yml` | M |
| T161 | The same file as `ci.yml`, or with the job renamed, fails `permissions_jobs`, `secrets` and `environment`, naming the workflow | M |
| T162 | Fails: `contents: write`, `issues: write` or `packages: write` in `publish`; `pages` or `id-token` in `build` or at top level | M |
| T163 | The signing key fails in `build`, workflow `env`, job `env`, an action's `with:`, or inline in `run:`. Only one step's `env:` in `publish` may hold it. Any other secret in `publish` fails | M |
| T164 | Disguised references fail in any workflow: `secrets['X']`, `toJSON(secrets)`, `SECRETS.X`, `secrets: inherit`. The current rule misses the second and third | M |
| T165 | `environment` fails on any other job or with any other name; string and `name:` forms pass in `publish`; `publish` using the key without the environment fails | M |
| T166 | Each broken publish fixture breaks only its intended rule and differs from `publish/good.yml` by at most 6 lines | S |

All are unit because they are static checks.

### Real workflow: unit, `tests/unit/workflows.bats`

| ID | Case | Pri |
|---|---|---|
| T167 | CI-T62 covers every `.yml` and `.yaml` in `WF_DIR` and requires `kernel-build.yml` | M |
| T168 | Triggers are exactly `pull_request` and `push` to `master`, plus `workflow_dispatch` | M |
| T169 | Path filters, evaluated against sample paths and identical for both events. **Match:** `linux.scm`, the defconfig, `keys/kernel-org.gpg`, a file in `keys/signatures/`, `ci/channels.lock`, `ci/image.lock`, `ci/setup-guix.sh`, `scripts/verify.sh`, stages `build` and `post-build`, both `scripts/lib/*.sh`, `scripts/export-kernel.sh`, `scripts/lib/export-nar.scm`, the workflow. **No match:** `README.md`, `docs/ci.md`, `keys/README.md`, an `openspec/` file, `tests/unit/lint.bats` | M |
| T170 | `build`: no secret, no environment, at most `contents: read`, timeout exactly 90 | M |
| T171 | `build` runs `verify.sh --from build --to post-build` with results under runner temp, no `continue-on-error` and no pipe (without `pipefail`, `\| tee` hides a failure) | M |
| T172 | Order is verify, export, upload. The `kernel` upload has no `if`, 14 days, `if-no-files-found: error`, and the export directory as path | M |
| T173 | `build` checks out the pull request head with the `github.sha` fallback and installs Guix before using it | M |
| T174 | No workflow-level concurrency setting can cancel a run on `master` | M |
| T175 | `publish` needs `build` and has the exact `if` above | M |
| T176 | `publish` has a constant concurrency group and `cancel-in-progress: false` | M |
| T177 | `publish` checks out `github.sha` (or the default) with full history, fetches `keyring:keyring`, then installs Guix, authenticates, and only then runs the step with the key. It downloads `kernel` | M |
| T178 | The key step writes the key under runner temp with a private mode, outside the site and every uploaded path, runs `make-substitute-site.sh`, and deletes the key in that same step | M |
| T179 | Pages upload, then deploy, come after the site step. No step in `publish` has `continue-on-error`, `always()`, `failure()` or `!cancelled()` | M |
| T180 | `publish` uses only `actions/*` and never runs `verify.sh`, `guix build` or `export-kernel.sh` | S |

### After the merge

| ID | Case | Level | Pri |
|---|---|---|---|
| T181 | A small store item named like the kernel goes through `export-kernel.sh`, then `make-substitute-site.sh`, then Guix restores it: proves both scripts agree on `kernel.json` | Integration | M |
| CI-T76 | Existing test, now also covering the two new scripts | Unit | M |

### Scenario map

| Scenario | Cases |
|---|---|
| Workflow requests more permissions | T161, T162, T167 |
| Fork pull request (both specs) | T170, T175, existing `pull_request_target` rule. Withholding secrets is GitHub's behavior: by hand |
| Workflow writes to the repository | Existing CI-T59, through T167 |
| Another job uses the signing key | T161, T163, T164 |
| Pull request updates the kernel | T168, T169, T171; real run in 2.4 |
| Change that cannot affect the kernel | T169; real run in 2.4 |
| Kernel does not build | T124, T125, T171, T172 |
| Successful build | T122, T130, T172 |
| Run from another branch | T165, T175; the environment restriction is a GitHub setting: 4.1 |
| Publish job output | T141, T154, T159, T178; real log in 4.2 |
| Kernel update merged | T132, T150, T175, T179; 4.2 |
| Commit does not authenticate | T177, T179, existing CI-T21 and T22 |
| Archive altered between jobs | T134, T156 |
| Pull request (nothing published) | T170, T175 |
| Laptop updates the kernel | T150, T181; real daemon in 4.3 |
| Altered archive | T152, T153 |
| Laptop computes another store path | By hand: documentation (3.6) and 4.3 |
| Key leaked | T151, T157; the procedure itself in 4.5 |

## 4. Deliberately not tested

- **Real GitHub behavior** (secret delivery, environment limits, Pages, redirects, CDN caching): tasks 2.4, 4.1 and 4.2.
- **The real daemon downloading:** it would need `/etc/guix/acl` changed. T150 runs the program the daemon calls; 4.3 covers the rest.
- **The actual kernel's archive:** needs a build. Small items use the same code.
- **An older run publishing after a newer one:** only the index order suffers; both kernels stay available.
- **A brief outage reducing the site to one kernel:** accepted in D4.
- **Reproducibility, performance, Clang/LTO, docs:** out of scope.

## 5. Slices

There is no S0: nothing is shared, and `manifest.scm` and `tests/stubs/` stay unchanged. Each slice has its own stubs. S1, S2 and S3 can run at the same time.

| Slice | IDs | Files owned | External resources |
|---|---|---|---|
| S1 | T122-T131 | `scripts/export-kernel.sh`, `scripts/lib/export-nar.scm`, `tests/unit/export-kernel.bats`, `tests/integration/export-kernel.bats`, `tests/fixtures/export-kernel/**` | Guix daemon (adds tiny store items) |
| S2 | T132-T159 | `scripts/make-substitute-site.sh`, `scripts/lib/substitute-narinfo.scm`, `tests/unit/make-substitute-site.bats`, `tests/integration/substitute-site.bats`, `tests/fixtures/substitute-site/**` | Loopback port chosen by the system |
| S3 | T160-T180 | `.github/workflows/kernel-build.yml`, `tests/unit/workflows.bats`, `tests/fixtures/workflows/**` | None |
| SJ | T181, CI-T76 | `tests/integration/kernel-substitute-chain.bats` | Daemon, loopback port |

Notes for the next agents:
- **CI-T76 stays red in S3's worktree** until S1 and S2 are merged. That is expected.
- **The rule checker is test code** (`tests/fixtures/workflows/lib.bash`), so the S3 test writer changes it and the implementer writes only the workflow.
- **Most of T161 to T163 already pass**, because today's checker rejects everything. The writer must show they fail against a checker with an over-broad exception. T160, `toJSON(secrets)`, `SECRETS.X` and the environment rejections are red today.
- **Background HTTP servers** must close bats' fd 3 and be killed in teardown.
- **Integration tests** must check that `GUIX_CONFIGURATION_DIRECTORY` is inside `TEST_ROOT` before calling `guix substitute`.

**Departure from the tasks:** 3.1 asks for a unit test of a malformed key. The unit environment has no Guix to parse one, so missing, empty and badly protected keys are unit (T137, T138) and malformed ones are integration (T154).

## 6. Resolved question

Pages may deploy from an environment other than `github-pages`: the README of
`actions/deploy-pages` v5.0.1 says "you may use a different environment name if
needed, but this is not recommended". The design keeps one `publish` job with the
environment `substitutes`.

## Addendum: only the commit's own kernel is signed

Added after the final review: a check of the package name alone would let a bad
build job get another kernel signed, for example under the path of a future
version. `scripts/make-substitute-site.sh` computes the expected path with
`scripts/lib/expected-kernel.scm`; `SUBSTITUTE_EXPECTED_PATH` replaces it in tests.

- CI-T182: the expected path is signed; the helper is not run when the variable is set.
- CI-T183, CI-T184: another hash or another version is refused, naming both paths.
- CI-T185 to CI-T187: a helper that fails or prints nothing, garbage, two lines or
  another package's path refuses.
- CI-T188: without the variable, the helper runs on this checkout's channel.
- CI-T189: a description with references is refused.
- CI-T190: previous kernels are kept although their paths differ.
- CI-T191: no workflow mentions `SUBSTITUTE_EXPECTED_PATH`.
- CI-T192 (integration): with the real Guix, a made-up kernel is refused and
  nothing is built.

CI-T158 now calls the signing helper directly, because the script refuses
references.
