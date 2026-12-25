# Design

## Context

All jobs of `ci.yml` check out the pull request's head commit, not GitHub's test
merge, so a passed run is a statement about that commit. The three test jobs already
need `authenticate`.

## Goals / Non-Goals

**Goals:** no repeated tests after a fast-forward merge; any doubt runs the tests.

**Non-Goals:** skipping by changed files.

## Decisions

### D1. The lookup is a step of `authenticate`

On a push it asks the API for runs of `ci.yml` with event `pull_request`, this exact
commit and conclusion `success`, and sets the job output `tested`. The test jobs run
unless it is exactly `true`. No extra job or runner start is needed.

The step never fails the job: every error, timeout or unexpected answer means "not
tested". A failed authentication still stops everything, as now.

Alternatives: removing the `push` trigger (a direct push would never be tested or
authenticated); comparing trees instead of commits (needed only for merge commits,
which this repository rarely makes).

### D2. Only pull request runs count

A run on `master` may itself have skipped the tests, so it is no evidence. On pull
requests nothing is skipped.

### D3. `actions: read` in `authenticate`

Reading runs is allowed by this permission only. The rule checker names the job.
`confirm-kernel-hash-before-publishing` makes the same change to the rule, with the
same text.

## Risks / Trade-offs

- [The substitute servers or the runner image changed since the pull request] -> not
  noticed on `master` until the next pull request. Guix is pinned and the time between
  both runs is usually short.
- [A flaky test passed by luck in the pull request] -> it is not run again. Accepted.
- [Skipped jobs could count as passed for a branch rule] -> they stand for a passed
  run of the same commit.

## Migration Plan

Independent of the other changes. Rollback: remove the step and the conditions.
