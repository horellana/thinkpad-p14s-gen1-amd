# Tasks

## 1. Facts to confirm first

- [ ] 1.1 Try the level A boot on a hosted runner without KVM; record whether the CPU flags are emulated, which checks pass and the time in `docs/results/`, and settle D6
- [x] 1.2 In a throwaway clone, authorize a test bot key and verify that `guix git authenticate` accepts its commits after the authorization and rejects them before it and after its removal

## 2. Choose and prepare the update

- [x] 2.1 Write the script that picks the version (D3, D5); unit tests with recorded release lists cover a point release, nothing new, a series without and with a point release, an ended or unlisted series, a release candidate, a skipped version and an unusable answer
- [x] 2.2 Let `update-linux.sh` take a given version; unit tests cover it and that the default is unchanged
- [x] 2.3 Write the comparison of enabled options and the list of accepted losses (D4); unit tests cover a lost, a disabled, a renamed, a new and an accepted option; a slow test runs it on the real 7.3 and 7.4 configurations, finds the two Binder options and `VME_BUS`, and accepts them
- [x] 2.4 Write the check of allowed changes; unit tests cover a valid point release, a valid series change and any other file, line or file mode

## 3. Workflow

- [x] 3.1 Extend the workflow rules for the bot key and `contents: write` in one job each; verify with fixtures that every other use still fails
- [ ] 3.2 Add the workflow up to `confirm`, without secrets; verify the unit suite and `actionlint` pass and that one real release goes through on GitHub
- [x] 3.3 Add `commit`, `publish` and `advance`; tests check the order, that a failure before `advance` leaves `master` alone, and that only a fast-forward is pushed
- [x] 3.4 Add `report`; unit tests cover a new failure, a repeated one, an ended series and closing after a success

## 4. Put it into use

- [x] 4.1 Document the setup, pausing, skipping, going back after a bad kernel and revoking both keys; update `CLAUDE.md`, whose rules forbid automatic pushes today; verify the lint tests pass
- [ ] 4.2 With the maintainer, create the bot key, its environment and its authorization; verify that another branch does not receive the secret
- [ ] 4.3 Verify a whole automatic point release: `guix pull` offers it, `guix build -n` announces a download, and it boots; record it in `docs/results/`
- [ ] 4.4 Verify that a forced failure opens one issue and leaves `master` alone, and that a skipped version is not taken
- [x] 4.5 Remove `kernel-watch` and its tests; verify the unit suite passes
