# Spec Delta

## Purpose

Lets the ThinkPad download the kernel built in CI instead of compiling it, with
each kernel on `master` signed and published without manual steps.

## ADDED Requirements

### Requirement: The signing key is only available to the publish job

The private key SHALL be stored as a secret of a GitHub environment that only
`master` can use. It SHALL NOT appear in the repository, in logs, in artifacts or in
the published site, and SHALL be a different key from the one that signs commits.
The public key SHALL be in the repository.

#### Scenario: Run from another branch
- **WHEN** a workflow run from a pull request or a branch other than `master` asks for the key
- **THEN** GitHub does not provide it

#### Scenario: Publish job output
- **WHEN** the publish job finishes, with or without an error
- **THEN** its log, artifacts and site do not contain the private key

### Requirement: A kernel on master is signed and published

After a push to `master` builds a kernel and its checks pass, CI SHALL sign and
publish that kernel without manual steps. Before signing it SHALL authenticate the
commit and check that the archive matches its description. When several publish
jobs wait at once, only the newest waiting one has to run.

#### Scenario: Kernel update merged
- **WHEN** a kernel update reaches `master` and its build passes
- **THEN** the site offers the new kernel, signed

#### Scenario: Commit does not authenticate
- **WHEN** the commit on `master` is not signed by an authorized key
- **THEN** nothing is signed and the published site does not change

#### Scenario: Archive altered between jobs
- **WHEN** the archive's hash or size does not match its description
- **THEN** nothing is signed and the published site does not change

#### Scenario: Pull request
- **WHEN** a pull request builds the kernel
- **THEN** nothing is signed or published

### Requirement: Only the kernel package is signed

CI SHALL refuse to sign any store item other than the kernel that the authenticated
commit's package definition yields.

#### Scenario: Build job hands over another package
- **WHEN** the archive's description names a store path of another package
- **THEN** nothing is signed and the published site does not change

#### Scenario: Build job hands over another kernel
- **WHEN** the description names a kernel store path that is not the one the commit yields
- **THEN** nothing is signed and the published site does not change

### Requirement: The published kernel is a valid substitute

The site SHALL let Guix download the kernel over HTTPS once its public key is
authorized. Guix SHALL reject it when the key is not authorized or the content does
not match its signature.

#### Scenario: Laptop updates the kernel
- **WHEN** the key and URL are configured and Guix computes a store path that is published
- **THEN** Guix downloads the kernel and does not compile it

#### Scenario: Altered archive
- **WHEN** the published archive was changed after signing
- **THEN** Guix refuses to install it

### Requirement: Local builds keep working

The laptop SHALL be able to build the kernel when no substitute matches or the
site does not answer. The documentation SHALL give a command that shows, before
installing, whether the kernel will be downloaded or compiled.

#### Scenario: Laptop's Guix computes another store path
- **WHEN** the laptop's Guix revision leads to a store path that is not published
- **THEN** the documented command shows that the kernel would be compiled

### Requirement: The key can be rotated

The documentation SHALL describe how to replace the signing key, and how to stop
trusting a lost or leaked one. That procedure SHALL be exercised once.

#### Scenario: Key leaked
- **WHEN** the maintainer follows the procedure
- **THEN** the laptop rejects kernels signed only with the old key
