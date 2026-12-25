# Tasks

## 1. Facts to confirm first

- [ ] 1.1 Build one kernel version on a runner and on the laptop with the same derivation and compare `guix hash -S nar`; record both hashes, and the differing files if any, in `docs/results/kernel-reproducibility.md`
- [ ] 1.2 Sign a small store item with a throwaway key, serve it as static files from a local HTTP server and verify that Guix downloads it when the key is authorized and refuses it when it is not or when a byte changes, without changing the system's authorized keys; record the commands in `docs/substitutes.md`

## 2. Build in CI

- [ ] 2.1 Write `scripts/export-kernel.sh` (D2), which writes the compressed nar and its JSON description; unit tests with a stubbed `guix` cover the description's fields, a missing kernel and a failed export, and an integration test restores a small real store item and finds the same hash
- [ ] 2.2 Write `.github/workflows/kernel-build.yml` (D1); extend `tests/unit/workflows.bats` to check its triggers, path filters, read-only permissions, 90-minute timeout, the `build` to `post-build` stages, and that the artifact is uploaded only on success; verify the hardening rules and `actionlint` pass
- [ ] 2.3 Document the workflow in `docs/ci.md` and `CLAUDE.md`, including why it is not a required check; verify the lint tests pass
- [ ] 2.4 Verify on GitHub that a pull request changing the package builds and uploads the artifact, and that one changing only documentation does not start the workflow; record times in `docs/results/ci-kernel-build.md`

## 3. Sign and publish

- [ ] 3.1 Write `scripts/sign-kernel.sh` (D3, D5, D6): download the artifact of a commit, make every check in `specs/kernel-substitutes/spec.md`, and write the signed site to a local directory; unit tests cover each refusal (pull request run, failed run, other workflow or repository, commit not on `master`, unauthenticated commit, different store path, altered archive, missing key, key readable by others) and that nothing is written on refusal
- [ ] 3.2 Make the site keep the last three kernels and print the publish command; unit tests cover the first kernel, a fourth one and signing the same kernel twice, and verify that the script never pushes
- [ ] 3.3 Add an integration test in which Guix reads and restores a site made by the script with a throwaway key; verify it fails when the signature or the archive is altered
- [ ] 3.4 Write `docs/substitutes.md`: trust model and its limits, creating and backing up the key, signing, publishing, checking with `guix build -n`, rotating the key and going back to local builds; verify that each documented command runs as written

## 4. Put it into use

- [ ] 4.1 With the maintainer, create the signing key and its backup, commit the public key, and create `horellana/guix-substitutes` with Pages; verify that `nix-cache-info` is served with HTTP 200 and no redirect
- [ ] 4.2 Sign and publish the current kernel; verify with `guix weather` or an equivalent query that the site offers it
- [ ] 4.3 After the maintainer adds the URL and key to the system configuration and reconfigures, verify on a store path the laptop does not have that `guix build -n` announces a download and that the kernel is not compiled
- [ ] 4.4 Run `vm-a` and `vm-b` against the downloaded kernel, then `scripts/smoke-check.sh` after booting it; record the results in `docs/results/`
- [ ] 4.5 Exercise the key rotation once and verify that the laptop rejects a kernel signed only with the old key

## Workflow follow-up

- Archive `add-github-ci` before this change, so that its rules are in the main specs.
- Decide separately how Clang and full LTO would be built.
