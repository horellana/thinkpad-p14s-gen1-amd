# Tasks

## 1. Facts to confirm first

- [ ] 1.1 Build one kernel version on a runner and on the laptop with the same derivation and compare `guix hash -S nar`; record both hashes, and the differing files if any, in `docs/results/kernel-reproducibility.md`
- [ ] 1.2 Sign a small store item with a throwaway key, serve it as static files from a local HTTP server and verify that Guix downloads it when the key is authorized and refuses it when it is not or when a byte changes, without changing the system's authorized keys; record the commands in `docs/substitutes.md`

## 2. Build in CI

- [x] 2.1 Write `scripts/export-kernel.sh` (D2), which writes the compressed nar and its JSON description; unit tests with a stubbed `guix` cover the description's fields, a missing kernel and a failed export, and an integration test restores a small real store item and finds the same hash
- [x] 2.2 Write `.github/workflows/kernel-build.yml` (D1); extend `tests/unit/workflows.bats` to check its triggers, path filters, read-only permissions, no secrets in `build`, 90-minute timeout, the `build` to `post-build` stages, and that the artifact is uploaded only on success; verify the hardening rules and `actionlint` pass
- [x] 2.3 Document the workflow in `docs/ci.md` and `CLAUDE.md`, including why it is not a required check; verify the lint tests pass
- [ ] 2.4 Verify on GitHub that a pull request changing the package builds and uploads the artifact, and that one changing only documentation does not start the workflow; record times in `docs/results/ci-kernel-build.md`

## 3. Sign and publish

- [ ] 3.1 Write `scripts/make-substitute-site.sh` (D3, D5): check the archive against its description, sign with a key file and write the site to a directory; unit tests cover an altered archive, a missing or malformed key, a key file readable by others, that nothing is written on refusal, and that the key never appears in the output or the site
- [x] 3.2 Make it keep the last three kernels from the live site; unit tests cover the first kernel, a fourth one, the same kernel twice, and a live site that is unreachable or holds an invalid file
- [x] 3.3 Add an integration test in which Guix reads and restores a site made with a throwaway key; verify it fails when the signature or the archive is altered
- [x] 3.4 Change the rules checked by `tests/unit/workflows.bats` to allow the signing secret, `pages: write`, `id-token: write` and the `substitutes` environment only in the `publish` job of `kernel-build.yml`; verify with fixtures that every other job, workflow and secret still fails
- [x] 3.5 Add the `publish` job (D2, D4): pushes to `master` and manual runs there only, after `build`, commit authentication before the key is used, one at a time; verify `workflows.bats` and `actionlint` pass
- [ ] 3.6 Write `docs/substitutes.md`: trust model and its limits, creating the key and storing it with `gh secret set --env substitutes`, checking with `guix build -n`, rotating the key and going back to local builds; verify that each documented command runs as written

## 4. Put it into use

- [ ] 4.1 With the maintainer, create the key pair, the `substitutes` environment restricted to `master`, its secret and Pages; delete the local private key, commit the public one, and verify that a run from another branch does not receive the secret
- [ ] 4.2 Publish the current kernel from `master`; verify that `nix-cache-info` answers HTTP 200 without a redirect, that the site offers the kernel and that the log does not contain the key
- [ ] 4.3 After the maintainer adds the URL and key to the system configuration and reconfigures, verify on a store path the laptop does not have that `guix build -n` announces a download and that the kernel is not compiled
- [ ] 4.4 Run `vm-a` and `vm-b` against the downloaded kernel, then `scripts/smoke-check.sh` after booting it; record the results in `docs/results/`
- [ ] 4.5 Exercise the key rotation once and verify that the laptop rejects a kernel signed only with the old key

## Workflow follow-up

- Archive `add-github-ci` before this change, so that its rules are in the main specs.
- Decide separately how Clang and full LTO would be built.
