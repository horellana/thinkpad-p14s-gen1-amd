# Spec Delta

## MODIFIED Requirements

### Requirement: Workflows run with least privilege

Every workflow SHALL declare top-level permissions of `contents: read` and no
other permission, except the release-watch job, which MAY add
`issues: write`, the kernel publish job, which MAY add `pages: write` and
`id-token: write`, and jobs that look up earlier runs, which MAY add
`actions: read`. No workflow SHALL use the `pull_request_target` event or any
secret other than `GITHUB_TOKEN`, except the kernel publish job, which MAY use the
substitute signing key. No workflow SHALL push, create commits,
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

#### Scenario: Another job uses the signing key
- **WHEN** any job other than the kernel publish job references the signing key
- **THEN** the unit test suite fails naming the workflow

## ADDED Requirements

### Requirement: Tests a commit already passed are not repeated on master

On a push to `master`, CI SHALL skip the test stages if the same commit already
passed all the checks of the same workflow in a pull request. Otherwise it SHALL run
them.

#### Scenario: Pull request merged by fast-forward
- **WHEN** a commit whose pull request checks all passed is pushed to `master`
- **THEN** the unit, integration and slow stages are skipped

#### Scenario: Direct push
- **WHEN** a commit without a pull request run is pushed to `master`
- **THEN** all the stages run

#### Scenario: Earlier run failed or did not finish
- **WHEN** the commit's pull request run failed, was cancelled or is still running
- **THEN** all the stages run

#### Scenario: Lookup fails
- **WHEN** GitHub does not answer the lookup or answers something unexpected
- **THEN** all the stages run

### Requirement: Every commit on master is authenticated

CI SHALL authenticate the channel on every push to `master`, also when the test
stages are skipped.

#### Scenario: Tests skipped
- **WHEN** a push to `master` skips the test stages
- **THEN** the commit signatures are still checked
