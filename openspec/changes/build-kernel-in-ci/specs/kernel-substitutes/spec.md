# Spec Delta

## Purpose

Lets the ThinkPad download the kernel built in CI instead of compiling it,
without giving GitHub the ability to publish a kernel the laptop would trust.

## ADDED Requirements

### Requirement: The signing key stays with the maintainer

The substitute signing key SHALL exist only under the maintainer's control. It
SHALL NOT be stored in a repository, a GitHub secret or a workflow artifact, and
SHALL be a different key from the one that signs commits. The public key SHALL be
in the repository.

#### Scenario: GitHub account or repository compromised
- **WHEN** an attacker can write to the repositories and replaces the published files
- **THEN** the laptop does not accept them as substitutes, because the attacker cannot sign them

### Requirement: Only a verified master build is signed

Before signing, the tool SHALL check that the artifact comes from a successful run
of the build workflow, started by a push to `master` of this repository; that its
commit authenticates and is on `master`; and that its store path is the one the
laptop computes for that commit. It SHALL refuse to sign otherwise.

#### Scenario: Artifact from a pull request
- **WHEN** the maintainer asks to sign the artifact of a pull request run
- **THEN** the tool refuses and signs nothing

#### Scenario: Store path differs
- **WHEN** the artifact's store path is not the one computed locally for the commit
- **THEN** the tool refuses and shows both paths

#### Scenario: Archive altered
- **WHEN** the archive's hash or size does not match its description
- **THEN** the tool refuses and signs nothing

### Requirement: Publishing is explicit

Signing SHALL leave the site ready in a local directory and print the command that
publishes it. Nothing SHALL be published without the maintainer running that
command.

#### Scenario: Kernel signed
- **WHEN** signing finishes
- **THEN** the public site has not changed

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
