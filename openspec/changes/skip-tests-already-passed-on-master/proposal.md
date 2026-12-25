# Proposal

## Why

Merges are fast-forward, so `master` receives exactly the commit that the pull
request tested. The `unit`, `integration` and `slow` jobs then run a second time on
identical content, about 6 minutes in three parallel jobs per merge.

## What Changes

- On a push to `master`, the three test jobs are skipped if `ci` already passed for
  that same commit in a pull request.
- `authenticate` always runs.
- If there is no such run, or it cannot be found out, all the tests run.

Out of scope: `kernel-build`, which has its own changes, and any skipping on pull
requests.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `continuous-integration`: tests that a commit already passed are not repeated on
  `master`, and a job that looks up earlier runs may read them. This capability comes
  from `add-github-ci` and is modified by `build-kernel-in-ci`; both have to be
  archived first.

## Impact

- `.github/workflows/ci.yml`, one small script, `tests/unit/workflows.bats`,
  `docs/ci.md`.
- On such pushes GitHub shows the three jobs as skipped.
