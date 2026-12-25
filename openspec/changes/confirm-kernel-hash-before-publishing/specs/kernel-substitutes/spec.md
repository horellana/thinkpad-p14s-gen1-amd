# Spec Delta

## ADDED Requirements

### Requirement: Only a confirmed kernel is signed

CI SHALL sign a kernel only if a second build, made in another run or job, gave the
same content hash for the same store path, or if the site already offers that store
path and hash with a valid signature.

#### Scenario: Pull request and master agree
- **WHEN** the pull request's build of the pushed commit and the build on `master` have the same store path and content hash
- **THEN** the kernel is signed and published without a further compilation

#### Scenario: Builds differ
- **WHEN** the two builds have the same store path and different content hashes
- **THEN** nothing is signed, the published site does not change and the run fails naming both hashes

#### Scenario: No pull request build
- **WHEN** the pushed commit has no successful pull request build, or its artifact has expired
- **THEN** a separate job on `master` compiles the kernel again and its hash is compared

#### Scenario: Kernel already published
- **WHEN** the site already offers the store path with the same hash and a valid signature
- **THEN** no second build is needed

### Requirement: The confirmed kernel is the signed one

The publish job SHALL refuse a kernel whose content hash is not the confirmed one.

#### Scenario: Kernel changed after the confirmation
- **WHEN** the archive given to the publish job has another content hash than the confirmed one
- **THEN** nothing is signed and the published site does not change
