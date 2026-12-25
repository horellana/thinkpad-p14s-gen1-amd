# Tasks

## 1. Confirm

- [ ] 1.1 Write the script that finds and compares a confirmation (D1); unit tests with stubbed `gh`, `curl` and `guix` cover each source, equal and different hashes, another store path, an expired artifact, an API error, and that a difference never starts another build
- [ ] 1.2 Make `make-substitute-site.sh` require the confirmed hash (D2); unit tests cover an equal, a different, a missing and a malformed one, and that the key is not used on refusal

## 2. Workflow

- [ ] 2.1 Allow `actions: read` only in the jobs that look up runs (D3); verify with fixtures that any other job and any write permission still fail
- [ ] 2.2 Add the `confirm` job and make `publish` need it; extend `workflows.bats` to check that it has no secret and no environment, runs only on `master` and passes its hash to the key step; verify the unit suite and `actionlint` pass
- [ ] 2.3 Update `docs/ci.md` and the trust section of `docs/substitutes.md`, including what two equal builds do not prove; verify the lint tests pass

## 3. Verify on GitHub

- [ ] 3.1 Verify that a merged kernel is confirmed by its pull request's build without a third compilation; record hashes and times in `docs/results/`
- [ ] 3.2 Verify in a throwaway branch, with `publish` removed, that a changed hash stops the run with both hashes in its log; delete the branch
