# Spec Delta

## MODIFIED Requirements

### Requirement: Workflows run with least privilege

Every workflow SHALL declare top-level permissions of `contents: read` and no
other permission, except the jobs that report a stopped update, which MAY add
`issues: write`, the job that plans the update, which MAY add `issues: read`, the
kernel publish job, which MAY add `pages: write` and
`id-token: write`, jobs that look up earlier runs, which MAY add `actions: read`,
and the job that advances `master`, which MAY add `contents: write`. No workflow SHALL use the `pull_request_target` event or any
secret other than `GITHUB_TOKEN`, except the kernel publish job, which MAY use the
substitute signing key, and the commit job of the kernel update, which MAY use the
bot's signing key. Except for that update, no workflow SHALL push or create commits.
No workflow SHALL create tags or releases, or merge pull requests.

#### Scenario: Workflow requests more permissions
- **WHEN** a workflow grants any permission beyond those allowed
- **THEN** the unit test suite fails naming the workflow

#### Scenario: Fork pull request
- **WHEN** a pull request comes from a fork
- **THEN** its checks run with no secrets and a read-only token

#### Scenario: Workflow writes to the repository
- **WHEN** a workflow other than the kernel update contains a step that pushes, commits, tags or merges
- **THEN** the unit test suite fails naming the workflow

#### Scenario: Another job uses the signing key
- **WHEN** any job other than the one it belongs to references a signing key
- **THEN** the unit test suite fails naming the workflow
