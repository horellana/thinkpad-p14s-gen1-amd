# Spec Delta

## MODIFIED Requirements

### Requirement: Kernel changes are built in CI

A workflow SHALL provide the kernel and run the `post-build` checks on it on every
pull request to `master` and every push to `master` that changes the channel, the
kernel.org keys and signatures, the Guix pin or the build scripts. It SHALL
compile the kernel unless a kernel with the same store path can be reused. It SHALL
also be possible to start it by hand.

#### Scenario: Pull request updates the kernel
- **WHEN** a pull request changes the kernel version
- **THEN** the workflow builds that kernel and reports success or failure on the pull request

#### Scenario: Change that cannot affect the kernel
- **WHEN** a push changes only documentation
- **THEN** the kernel is not built

#### Scenario: Kernel does not build
- **WHEN** the build or a `post-build` check fails
- **THEN** the workflow fails and no kernel artifact is uploaded

## ADDED Requirements

### Requirement: A published kernel is not compiled again

When the substitute site offers the store path that the commit yields, with a valid
signature of the repository's key, CI SHALL download that kernel instead of
compiling it.

#### Scenario: Script change that leaves the kernel as it is
- **WHEN** a pull request changes a build script and the kernel's store path is already published
- **THEN** the run downloads the kernel, checks it and does not compile it

#### Scenario: Site does not answer
- **WHEN** the site is unreachable or its signature does not verify
- **THEN** the run compiles the kernel

### Requirement: Runs of one pull request share the kernel they compiled

A run of a pull request SHALL reuse a kernel with the same store path compiled by an
earlier run of the same pull request. A missing or damaged stored kernel SHALL only
cost a compilation, never a failed run.

#### Scenario: Second push without a kernel change
- **WHEN** a pull request whose kernel was compiled receives a push that does not change the store path
- **THEN** the new run does not compile the kernel

#### Scenario: Stored kernel is damaged
- **WHEN** the stored kernel does not match its description
- **THEN** the run compiles the kernel

### Requirement: Master never takes a kernel from a pull request

A run on `master` SHALL compile a kernel that is not published yet. It SHALL NOT use
a kernel stored by a pull request run.

#### Scenario: New kernel merged
- **WHEN** a kernel version that only its pull request has built reaches `master`
- **THEN** the run on `master` compiles it

### Requirement: Runs report where the kernel came from

Each run SHALL state in its summary whether the kernel was compiled, downloaded from
the site or reused from an earlier run.

#### Scenario: Kernel downloaded
- **WHEN** a run gets the kernel from the site
- **THEN** its summary says so and names the store path
