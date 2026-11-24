# Spec Delta

## Purpose

Keep the kernel package on kernel.org's latest stable release through a script, never editing the version or hash by hand.

## ADDED Requirements

### Requirement: Latest stable detection
The update script SHALL target the `latest_stable` field of `https://www.kernel.org/releases.json`, series jumps included.

#### Scenario: Already up to date
- **WHEN** the package version equals `latest_stable`
- **THEN** the script reports there is nothing to do, modifies no files and exits with code 0

#### Scenario: New patch release
- **WHEN** `latest_stable` is a higher version within the same series
- **THEN** the script updates the package version and hash to that version

#### Scenario: Upstream older than the package
- **WHEN** `latest_stable` is lower than the package version
- **THEN** the script refuses, modifies no files and exits with code 1

#### Scenario: Series jump
- **WHEN** `latest_stable` belongs to a later series than the package
- **THEN** the script updates version, hash and defconfig, and prints the new configuration symbols for review

### Requirement: Signature verification before pinning the hash
The script MUST verify kernel.org's OpenPGP signature of the tarball before writing its hash; if verification fails, it MUST abort without modifying any file.

#### Scenario: Valid signature
- **WHEN** the tarball signature verifies against the kernel.org developers' keys
- **THEN** the script writes the tarball's sha256 hash into the package

#### Scenario: Invalid or missing signature
- **WHEN** the signature does not verify or cannot be downloaded
- **THEN** the script exits with a non-zero code and the repository is left unchanged

### Requirement: Verified signature kept in the repository
After a successful update the script SHALL store the verified `linux-<version>.tar.sign` under `keys/signatures/`, written only together with the new version and hash.

#### Scenario: Signature stored
- **WHEN** the script updates the package to a new version
- **THEN** `keys/signatures/linux-<version>.tar.sign` exists and verifies the new version's `.tar` with the pinned keyring

#### Scenario: Failed update leaves no signature
- **WHEN** an update aborts before writing the package
- **THEN** no new signature file is written

### Requirement: Network failures without partial effects
Every network request made by the script SHALL have an explicit timeout, and any network or format error MUST abort without leaving half-modified files.

#### Scenario: kernel.org does not respond
- **WHEN** the `releases.json` request times out
- **THEN** the script exits with a non-zero code and modifies no files

### Requirement: Validation build by default
After updating, the script SHALL build the package by default and skip the build only with `--no-build`; it does not commit, push, `guix pull` or reconfigure.

#### Scenario: Normal run
- **WHEN** the script updates to a new version without `--no-build`
- **THEN** it builds the package and reports the result and elapsed time

#### Scenario: Build fails after updating
- **WHEN** the validation build fails
- **THEN** the updated files are kept for inspection, the failure is reported and the script exits with a non-zero code

#### Scenario: No build
- **WHEN** the script runs with `--no-build`
- **THEN** it updates the files and exits without building
