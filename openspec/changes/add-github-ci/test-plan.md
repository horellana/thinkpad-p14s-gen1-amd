# Test plan: add-github-ci

Written by test-planner; open questions resolved by the maintainer (end of
file). Test ids use the prefix `CI-T<n>` in test names. All tests are offline.
Unit: `guix shell --pure -m manifest.scm -- bats -r tests/unit`. Integration:
`guix shell -m manifest.scm -- bats -r tests/integration --filter-tags '!slow'`.
Use `command grep` (never bare grep), ASCII and English only, `nice -n 20` for
heavy commands. Reuse `tests/helpers/common.bash` (`common_setup`,
`use_stubs`, `tree_checksum`, `copy_repo_tree`, `make_test_key`,
`export_keyring`), `tests/stubs/guix`, and `tests/fixtures/update-linux/bin/curl`
(logging curl wrapper; exit 28 when an argument matches
`CURL_STUB_TIMEOUT_MATCH`) without editing them.

## Interfaces

- `ci/setup-guix.sh`: reads `CI_GUIX_LOCK` (lock file path, default
  `ci/guix-install.lock`), `CI_GUIX_MIRROR` (base URL of tarball and `.sig`;
  `file://` in tests), `CI_GUIX_KEYS` (default `ci/guix-release-keys.asc`),
  `RUNNER_TEMP`, `GITHUB_PATH`, `CI_GUIX_INSTALLER` (default
  `ci/vendor/guix-install.sh`; revision 2: the installer is vendored, never
  downloaded, and its SHA-256 is still checked). Downloads
  with curl and `--max-time`. If it calls `sudo`, tests put a pass-through
  `sudo` stub on PATH. Private GNUPGHOME for verification.
- `scripts/authenticate-channel.sh [DIR]` (default `.`): reads `DIR/README.md`
  introduction, authenticates DIR up to `git -C DIR rev-parse HEAD`. The
  workflow creates the local `keyring` branch, not the script.
- `scripts/kernel-watch.sh`: `KERNEL_WATCH_RELEASES_URL` (default
  `https://www.kernel.org/releases.json`); finds `linux.scm` relative to its own
  repo; prints `stable <x.y.z>` / `series <a.b>` lines.
- `tests/stubs/gh`: logs argv to `STUB_LOG`; state file `GH_STUB_ISSUES`
  (state, number, title, body). `issue list` honours `--state`
  (open/closed/all, default open), `--limit` (default 30), `--json`, `--jq`;
  ignores `--search`. `issue create` reads `--title`/`-t`,
  `--body`/`-b`/`--body-file`, appends, prints a URL. `GH_STUB_FAIL=list|create`
  makes that call exit 1. Other subcommands: logged, exit 1.
- Job ids: `authenticate`, `unit`, `integration`, `slow` (ci.yml);
  `kernel-watch` (kernel-watch.yml); `build-spike` (build-spike.yml).
- Workflow rules live in `tests/fixtures/workflows/lib.bash` and read YAML with
  `yq` (mikefarah). Fixture cases pass once written (they test the checker);
  prove each broken fixture fails and the good one passes. Real-workflow cases
  are the red ones.

## S1 Guix setup (tests/unit/ci-setup.bats, tests/fixtures/ci-setup/)

- T1 must: success path (fixture tarball, `.sig` by a pinned test key, fixture
  installer). Installer runs once with `GUIX_BINARY_FILE_NAME` = file equal to
  the tarball; log shows `guix pull --channels=<repo>/ci/channels.lock
  --profile=<under RUNNER_TEMP>` without `--disable-authentication`;
  `<profile>/bin` appended to `$GITHUB_PATH`; exit 0.
- T2 should: installer stdin gets empty answers (`yes ''`).
- T3 must: tarball SHA-256 mismatch: nonzero, stderr names tarball and
  mismatch, installer marker absent, no `guix pull`.
- T4 must: installer SHA-256 mismatch: nonzero, installer never executed, no
  pull.
- T5 must: good signature by an unpinned key: nonzero, error says signer not
  pinned, installer not run.
- T6 must: SHA matches but `.sig` covers other bytes: nonzero, installer not run.
- T7 should: pinned primary key signing with a subkey is accepted (match on
  VALIDSIG primary-key fingerprint field).
- T8 must: missing `.sig` (file:// 404): nonzero naming the URL, installer not run.
- T9 should: curl timeout (exit 28) on tarball: nonzero naming the URL.
- T10 must: every curl call carries `--max-time` or `-m`.
- T11 should: lock without installer SHA-256 fails before any download, naming
  the key.
- T12 should: `guix pull` failure makes setup exit nonzero.
- T13 should: setup runs `guix describe` with the pulled profile.
- T14 must: real `ci/channels.lock`: exactly one `(channel`, named `guix`,
  40-hex commit, introduction equal to Guix's official one (values from local
  `guix describe -f channels`: commit 9edb3f66fd807b096b48283debdcddccfea34bad,
  fingerprint "BBB0 2DDF 2CEA F6A8 0D1D  E643 A2A0 6DF2 A33A 54FA"); not under
  `channel/`.
- T15 must: real `ci/guix-install.lock`: all keys; tarball name
  `guix-binary-<ver>.x86_64-linux.tar.xz`; two 64-hex SHA-256; 40-hex installer
  commit; no installer URL key (revision 2); exactly three distinct
  40-hex fingerprints.
- T15b must: real `ci/guix-release-keys.asc` holds exactly the three pinned
  fingerprints (gpg --show-keys in a private GNUPGHOME).
- T16 should: a run leaves a repo copy unchanged (`tree_checksum`); downloads
  under RUNNER_TEMP/TMPDIR.

## S2 Authentication (tests/unit/authenticate-channel.bats, tests/integration/channel-auth.bats)

- T17 must: fixture repo with README snippet: `guix git authenticate` receives
  the commit, the fingerprint as one argument (spaces kept), `--end=<HEAD>`
  (argv-dumping local guix).
- T18 must: README without `make-channel-introduction`: nonzero, names
  README.md, guix not called.
- T19 should: non-40-hex commit or no fingerprint: fails, guix not called.
- T20 must (integration): existing README case rewritten to call the script on
  a clone; keep the fingerprint-in-.guix-authorizations assertion.
- T21 must (integration): unsigned commit on HEAD, script fails, output
  mentions the signature.
- T22 must (integration): commit signed by an unauthorized key (stand-in for
  GitHub web-flow): script fails.
- T23 should (integration): clone without local `keyring` branch: fails,
  message names `keyring`.

## S3 Release watch (tests/unit/kernel-watch.bats, tests/fixtures/kernel-watch/)

- T24 should: gh stub filters by state, honours limit, appends, fails on
  unknown subcommands.
- T25 must: 7.3.6 packaged, 7.3.7 listed: one create `linux 7.3.7 available`;
  stdout `stable 7.3.7`.
- T26 must: numeric compare: 7.3.9 vs 7.3.10 -> `linux 7.3.10 available`;
  series 7.9 vs 7.10.1 -> `linux series 7.10 available`.
- T27 must: `%linux-version` "7.4" with 7.4.1 listed -> `linux 7.4.1 available`.
- T28 must: up to date (fixture also has older longterm and a mainline RC): no
  create, exit 0, empty stdout.
- T29 should: packaged newer than listed (7.3.8 vs 7.3.7): no issue.
- T30 must: 7.3.6 + stable 7.4.1 -> `linux series 7.4 available`; 7.3.7 and
  7.4.1 listed -> two issues, two lines; 7.4.1 and 7.5.2 -> only series 7.5.
- T31 must: only mainline 7.4-rc3 (plus linux-next) newer: no series issue.
- T32 should: mainline "7.4" without stable 7.4.x: no series issue.
- T33 must: packaged series `iseol: true`, 7.4.1 exists: series issue body
  says "end of life".
- T34 must: no 7.3.x entry, 7.4.1 exists: series issue body says not listed.
- T35 must: open issue with exact title exists: no create, exit 0.
- T35b must: closed issue with exact title exists: no create, exit 0
  (maintainer decision: closed means skipped).
- T36 must: two runs on the same stateful stub: exactly one issue with the title.
- T37 should: near-match titles (`linux 7.3.70 available`, suffixed title) do
  not suppress.
- T38 should: matching issue beyond the first 30 (open or closed) still
  suppresses.
- T39 must: `issue list` fails: nonzero, no create.
- T40 should: `issue create` fails: nonzero.
- T41 must: missing file:// URL and curl timeout (exit 28): nonzero, stderr
  names the URL, no create.
- T42 must: not JSON; no `releases`; only unparsable or mainline versions:
  nonzero, clear error, no create.
- T43 must: releases curl call carries `--max-time`.
- T44 must: a run that opens an issue leaves repo copy and refs unchanged; gh
  log has only `issue list`/`issue create`; curl fetched only the releases URL;
  `update-linux.sh` never ran.
- T45 should: `%linux-version` missing/unparsable: fails, no create.
- T46 should: real `linux.scm` with a fixture listing its version as newest:
  no issue.

## S4 Workflows (tests/unit/workflows.bats, tests/unit/verify-ci.bats, tests/fixtures/workflows/)

- T47 must: good fixture passes every rule; each broken fixture differs by one break.
- T48 must: no top-level `permissions`: fails naming the file.
- T49 must: top-level `write-all`, `read-all`, `contents: write`: each fails.
- T50 must: top-level `issues: write`: fails.
- T51 must: job-level `issues: write` on any job but `kernel-watch` in
  kernel-watch.yml fails; job-level `pull-requests`, `id-token`,
  `actions: write` anywhere fail.
- T52 must: `kernel-watch` job with `contents: read` + `issues: write` passes.
- T53 must: `@v4`, `@main`, 7-hex short SHA: each fails naming workflow and action.
- T54 should: job-level reusable workflow pinned by tag fails; `@<40hex> # v4` passes.
- T55 must: job without `timeout-minutes` fails naming the job; 351 fails; 350 passes.
- T56 should: non-literal `${{ }}` timeout fails.
- T57 must: `pull_request_target` in map, list and string form fails.
- T58 must: `secrets.OTHER` fails, `secrets.GITHUB_TOKEN` passes; should:
  `secrets: inherit` and `secrets['X']` fail.
- T59 must: `run:` with `git push|commit|tag|merge`, `gh pr merge`,
  `gh release create` fails; `git branch keyring origin/keyring` and
  `git fetch` pass.
- T60 must: fixture with an invalid expression fails actionlint.
- T61 should: actionlint from the manifest is 1.7.7 or newer.
- T62 must: `.github/workflows` has `ci.yml`, `kernel-watch.yml`,
  `build-spike.yml`; every rule T48-T60 passes on each; actionlint clean.
- T63 must: ci.yml triggers exactly `pull_request` and `push`, branches
  `[master]`, no `paths`/`paths-ignore`, no `types:` dropping `synchronize`.
- T64 must: jobs `authenticate`, `unit`, `integration`, `slow`; the last three
  `needs: authenticate` with no job-level `if` using `always()`, `failure()`,
  `!cancelled()`.
- T65 must: `unit`, `integration`, `slow` run `scripts/verify.sh --from S --to S`
  each with its own stage; no step mentions build, post-build, system-build,
  vm-a, vm-b as a stage, nor `guix system`, direct `guix build`,
  `run-level-*`, `qemu`.
- T66 must: every verify.sh step sets `VERIFY_RESULTS_DIR` under
  `runner.temp`/`RUNNER_TEMP`; upload-artifact of that path with `if: always()`
  or `!cancelled()`.
- T67 must: every checkout in ci.yml uses `github.event.pull_request.head.sha`
  (fallback `github.sha`); `authenticate` checkout has `fetch-depth: 0`;
  `authenticate` runs `scripts/authenticate-channel.sh`.
- T68 must: every ci.yml job runs `ci/setup-guix.sh` before any step calling
  `guix`, `verify.sh` or `authenticate-channel.sh`.
- T69 should: `concurrency` keyed by PR or ref with `cancel-in-progress`.
- T70 must: kernel-watch.yml triggers exactly `schedule` (cron) and
  `workflow_dispatch`; runs `scripts/kernel-watch.sh`; should: `GH_TOKEN` from
  `github.token`/`secrets.GITHUB_TOKEN`, checkout `ref: master`, no setup-guix.
- T71 must: build-spike.yml only trigger `workflow_dispatch`.
- T72 must: spike runs `verify.sh --from build --to post-build` with
  `VERIFY_RESULTS_DIR` outside the checkout and upload-artifact with
  `if: always()`; should: records nproc, /proc/cpuinfo, free, df before and
  after, /dev/kvm check, `/usr/bin/time -v`, runs setup-guix.
- T73 must (maintainer decision): the spike build step has a step-level
  `timeout-minutes` lower than the job's.
- T74 should (verify-ci.bats): `verify.sh --from unit --to unit` with a failing
  stub stage and `VERIFY_RESULTS_DIR` outside the repo exits 1; TSV has one
  row `unit fail`.
- T75 should (verify-ci.bats): such a run leaves the repo copy's docs/results
  unchanged.

## SJ after merge

- T76 must (tests/unit/ci-wiring.bats): every repo script a workflow `run:`
  invokes exists and is executable; `ci/channels.lock` exists.
- T77 must (tests/unit/lint.bats): shellcheck -x on `ci/*.sh`; no non-ASCII in
  `ci/` and `.github/`; no bare grep in `ci/`.
- T78 should (tests/unit/lint.bats, after doc-writer): README.md, CLAUDE.md,
  docs/ci.md ASCII only.

## Deliberately untested

Exact timeout values; real downloads, hashes, guix weather, real pull and
installer (tasks 1.2, 1.3, 7.1); GitHub-side behavior (fork tokens, required
checks, merge buttons, cron firing); same Guix on two days (static pins plus
one recorded `guix describe`); real gh search semantics; hardening beyond the
spec; bare grep inside workflow `run:` blocks; one-commit-per-pin process rule;
doc content beyond ASCII; single README parser (reviewer reads the code).

## Slices

| Slice | Ids | Owns |
|---|---|---|
| S1 | T1-T16 | `ci/setup-guix.sh`, `ci/guix-install.lock`, `ci/channels.lock`, `ci/guix-release-keys.asc`, `tests/unit/ci-setup.bats`, `tests/fixtures/ci-setup/**` |
| S2 | T17-T23 | `scripts/authenticate-channel.sh`, `tests/unit/authenticate-channel.bats`, `tests/integration/channel-auth.bats` |
| S3 | T24-T46 | `scripts/kernel-watch.sh`, `tests/stubs/gh`, `tests/unit/kernel-watch.bats`, `tests/fixtures/kernel-watch/**` |
| S4 | T47-T75 | `manifest.scm`, `.github/workflows/*.yml`, `tests/unit/workflows.bats`, `tests/unit/verify-ci.bats`, `tests/fixtures/workflows/**` |
| SJ | T76-T78 | `tests/unit/ci-wiring.bats`, `tests/unit/lint.bats` |

## Resolved questions

1. YAML is read with `yq` (mikefarah), added to `manifest.scm`.
2. Release public keys are committed as `ci/guix-release-keys.asc`.
3. The spike build step has its own timeout below the job's (T73 is must).
4. Any issue with the same title, open or closed, suppresses a new one.

## Revision 2 (vendored installer, maintainer decision)

- T4 must: the vendored installer's SHA-256 differs from the pin: nonzero,
  installer never executed, no pull.
- T10 must: curl is called only for the tarball and its `.sig` (two calls on
  success), each with `--max-time`; nothing is fetched from codeberg.org.
- T15c must: real `ci/vendor/guix-install.sh` exists and its SHA-256 equals
  `GUIX_INSTALLER_SHA256` in the real lock; its `GPG_SIGNING_KEYS`
  fingerprints equal the lock's three fingerprints.
- T77 excludes `ci/vendor/` from shellcheck and the bare-grep check (upstream
  file, kept byte-identical), but not from the ASCII check if it is ASCII;
  otherwise it is excluded and the exclusion is named in the test.

## Revision 3 (CA settings for later steps)

Unit, in `tests/unit/ci-setup.bats` (slice S1). `ci/setup-guix.sh` also reads
`GITHUB_ENV` and `CI_GUIX_CERT_DIR` (default `/etc/ssl/certs`).

- T81 must: a successful run adds exactly `SSL_CERT_DIR=<dir>`,
  `SSL_CERT_FILE=<dir>/ca-certificates.crt` and
  `GIT_SSL_CAINFO=<dir>/ca-certificates.crt` to `$GITHUB_ENV` and keeps its
  existing content.
- T82 must: unset `GITHUB_ENV`: nonzero, stderr says it is not set, stops
  before any download (no curl call, installer not run, no pull).
- T83 must: missing `ca-certificates.crt`: nonzero naming the file, stops
  before any download, `$GITHUB_ENV` unchanged.
- T84 must: empty `ca-certificates.crt`: same as T83.
