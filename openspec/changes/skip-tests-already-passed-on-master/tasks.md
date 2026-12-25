# Tasks

## 1. Lookup

- [x] 1.1 Write the lookup script (D1, D2); unit tests with a stubbed `gh` cover a passed, failed, cancelled and running pull request run, another commit, a push run, no run, an API error, a timeout and invalid JSON, and only the first gives `true`

## 2. Workflow

- [x] 2.1 Allow `actions: read` only in the jobs that look up runs; verify with fixtures that any other job still fails
- [x] 2.2 Add the step and the conditions to `ci.yml`; extend `workflows.bats` to check that `authenticate` has no condition, that the lookup runs only on a push and that the test jobs run for any output other than `true`; verify the unit suite and `actionlint` pass
- [x] 2.3 Document it in `docs/ci.md`, with how to run all the tests on `master` anyway; verify the lint tests pass

## 3. Verify on GitHub

- [ ] 3.1 Verify that a fast-forward merge skips the three jobs and still authenticates, and that a push to `master` without a pull request run, for example a documentation commit the maintainer approves, runs them; record both run numbers in `docs/results/`
