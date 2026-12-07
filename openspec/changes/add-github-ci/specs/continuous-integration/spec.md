## Purpose

Run the repository's cheap verification stages and the channel
authentication check on GitHub for every change to `master`, with a pinned
Guix and least-privilege workflows that never publish or commit anything.

## ADDED Requirements

### Requirement: CI runs on pull requests and pushes to master

The CI workflow SHALL run on every pull request whose base is `master` and on
every push to `master`. It SHALL run the checks `authenticate`, `unit`,
`integration` and `slow`. It SHALL NOT build the kernel, run `post-build`,
`system-build`, `vm-a` or `vm-b`.

#### Scenario: Pull request to master
- **WHEN** a pull request targeting `master` is opened or updated
- **THEN** the checks `authenticate`, `unit`, `integration` and `slow` run on its head commit

#### Scenario: Push to master
- **WHEN** a commit is pushed to `master`
- **THEN** the same four checks run on that commit

#### Scenario: Expensive stages are not run
- **WHEN** any CI run completes
- **THEN** no kernel build, VM boot or system build has been started by it

### Requirement: Checks reuse the verification stages

Each of `unit`, `integration` and `slow` SHALL run through
`scripts/verify.sh --from <stage> --to <stage>`, so CI and local runs execute
the same commands. The run's timings file SHALL be written outside the
repository and published as a workflow artifact, and SHALL NOT be committed.

#### Scenario: Stage fails in CI
- **WHEN** a bats test in the `unit` stage fails
- **THEN** the `unit` check fails and its artifact contains the timings file with `unit` marked `fail`

#### Scenario: No results written to the repository
- **WHEN** a CI check finishes
- **THEN** `docs/results/` in the checkout has no new file

### Requirement: Guix revision is pinned by the repository

Every `guix` command a CI check runs SHALL use the Guix revision named in
`ci/channels.lock`. Guix SHALL be installed from the release tarball named in
the repository, accepted only when its SHA-256 matches the pinned value and its
OpenPGP signature is valid and made by one of the pinned release-key
fingerprints. The installer script SHALL be accepted only when its SHA-256
matches the pinned value.

#### Scenario: Same commit, same Guix
- **WHEN** CI runs twice on the same commit on different days
- **THEN** `guix describe` reports the same `guix` channel commit in both runs

#### Scenario: Tampered tarball
- **WHEN** the downloaded Guix tarball's SHA-256 differs from the pinned value
- **THEN** the setup fails before running the installer

#### Scenario: Signature by an unpinned key
- **WHEN** the tarball signature is valid but made by a key whose fingerprint is not pinned
- **THEN** the setup fails before running the installer

#### Scenario: Tampered installer script
- **WHEN** the installer script's SHA-256 differs from the pinned value
- **THEN** the setup fails without executing it

### Requirement: Channel authentication check

The `authenticate` check SHALL run `guix git authenticate` from the channel
introduction published in `README.md` up to the commit under test, using the
`keyring` branch. For a pull request the commit under test SHALL be the PR's
head commit, not a merge commit GitHub creates. The other checks SHALL NOT run
when `authenticate` fails.

#### Scenario: Signed history authenticates
- **WHEN** every commit from the introduction to the head is signed by a key in `.guix-authorizations`
- **THEN** the `authenticate` check passes

#### Scenario: Unsigned commit in a pull request
- **WHEN** a pull request contains a commit that is unsigned or signed by a key not in `.guix-authorizations`
- **THEN** the `authenticate` check fails, and `unit`, `integration` and `slow` do not run

#### Scenario: Commit created by a GitHub merge button
- **WHEN** `master` receives a commit signed by GitHub's web-flow key
- **THEN** the `authenticate` check on that push fails

### Requirement: Workflows run with least privilege

Every workflow SHALL declare top-level permissions of `contents: read` and no
other permission, except the release-watch job, which MAY add
`issues: write`. No workflow SHALL use the `pull_request_target` event or any
secret other than `GITHUB_TOKEN`. No workflow SHALL push, create commits,
tags or releases, or merge pull requests.

#### Scenario: Workflow requests more permissions
- **WHEN** a workflow grants any permission beyond those allowed
- **THEN** the unit test suite fails naming the workflow

#### Scenario: Fork pull request
- **WHEN** a pull request comes from a fork
- **THEN** its checks run with no secrets and a read-only token

#### Scenario: Workflow writes to the repository
- **WHEN** a workflow contains a step that pushes, commits, tags or merges
- **THEN** the unit test suite fails naming the workflow

### Requirement: Actions are pinned to commits

Every action a workflow uses SHALL be referenced by a full 40-character
commit SHA.

#### Scenario: Action referenced by tag
- **WHEN** a workflow uses an action as `owner/name@v4`
- **THEN** the unit test suite fails naming the workflow and the action

### Requirement: Every job has an explicit timeout

Every job SHALL set `timeout-minutes`, and no value SHALL exceed 350.

#### Scenario: Job without a timeout
- **WHEN** a workflow job has no `timeout-minutes`
- **THEN** the unit test suite fails naming the job

### Requirement: Workflows are statically valid

Every workflow file SHALL pass `actionlint` with the version provided by
`manifest.scm`.

#### Scenario: Invalid expression
- **WHEN** a workflow contains a syntax or expression error that actionlint reports
- **THEN** the unit test suite fails

### Requirement: Build measurement on demand

A manually triggered workflow SHALL attempt the kernel build and `post-build`
on a standard hosted runner. It SHALL publish as an artifact the wall time,
peak memory, disk use before and after, CPU model and flags, and whether
`/dev/kvm` is present and usable. It SHALL run only when triggered by hand and
SHALL NOT be a required check.

#### Scenario: Manual measurement run
- **WHEN** the maintainer triggers the build measurement workflow
- **THEN** its artifact contains each listed measurement, even if the build ran out of time or memory

#### Scenario: Not triggered by changes
- **WHEN** a pull request is opened or a commit is pushed
- **THEN** the build measurement workflow does not run
