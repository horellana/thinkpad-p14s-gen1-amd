# Spec Delta

## Purpose

Builds and checks the packaged kernel on hosted runners, so that a change that
does not build is found before it is merged and the result can be reused.

## ADDED Requirements

### Requirement: Kernel changes are built in CI

A workflow SHALL build the kernel and run the `post-build` checks on every pull
request to `master` and every push to `master` that changes the channel, the
kernel.org keys and signatures, the Guix pin or the build scripts. It SHALL also
be possible to start it by hand.

#### Scenario: Pull request updates the kernel
- **WHEN** a pull request changes the kernel version
- **THEN** the workflow builds that kernel and reports success or failure on the pull request

#### Scenario: Change that cannot affect the kernel
- **WHEN** a push changes only documentation
- **THEN** the kernel is not built

#### Scenario: Kernel does not build
- **WHEN** the build or a `post-build` check fails
- **THEN** the workflow fails and no kernel artifact is uploaded

### Requirement: The build has no authority

The build workflow SHALL run with a read-only token and no secrets. It SHALL NOT
sign, publish or commit anything.

#### Scenario: Pull request from a fork
- **WHEN** a pull request from a fork changes the build workflow or its scripts
- **THEN** its run has access to no signing key and cannot change what the laptop downloads

### Requirement: The built kernel is handed over with its identity

A successful run SHALL upload one artifact with the kernel as an unsigned archive
and a description naming the commit, the Guix revision, the store path, the
archive's hash and size, and the store items it refers to.

#### Scenario: Successful build
- **WHEN** the build and its checks pass
- **THEN** the artifact holds the archive, and its description matches the archive's hash and size
