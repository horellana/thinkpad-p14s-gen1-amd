# Spec Delta

## Purpose

Distribute the ThinkPad P14s Gen 1 AMD kernel as an authenticated Guix channel that the system configuration can consume like any other channel.

## ADDED Requirements

### Requirement: Consumable Guix channel
The repository SHALL be a valid Guix channel named `thinkpad-p14s-gen1-amd` that, once declared in the user's `channels.scm` and after `guix pull`, exposes module `(thinkpad-p14s-gen1-amd packages linux)` with the public variable `linux-thinkpad-p14s-gen1-amd`.

#### Scenario: Import the kernel from the system configuration
- **WHEN** the channel is declared and `guix pull` has run
- **THEN** a system configuration with `(use-modules (thinkpad-p14s-gen1-amd packages linux))` and `(kernel linux-thinkpad-p14s-gen1-amd)` evaluates without error in `guix system build`

#### Scenario: Local use without publishing
- **WHEN** the absolute path of the checkout's `channel/` directory is passed with `-L` to `guix build` or `guix system build`
- **THEN** the package resolves from the checkout without `guix pull`

### Requirement: No nonguix dependency
The channel MUST NOT declare channel dependencies on, or import modules from, nonguix (`nongnu`, `nonguix`); it may only depend on the `guix` channel.

#### Scenario: Channel without nonguix
- **WHEN** `guix pull` runs with only the `guix` and `thinkpad-p14s-gen1-amd` channels
- **THEN** the pull succeeds and `guix build linux-thinkpad-p14s-gen1-amd` evaluates without error

### Requirement: Channel authentication
The channel MUST publish an introduction (initial commit and the user's OpenPGP fingerprint), a `.guix-authorizations` file and a `keyring` branch holding the public key, so that `guix pull` rejects commits not signed by an authorized key.

#### Scenario: Signed commit
- **WHEN** the user runs `guix pull` up to a commit signed with their authorized key
- **THEN** channel authentication passes

#### Scenario: Unauthorized commit
- **WHEN** the channel branch contains an unsigned commit or one signed by a key not listed in `.guix-authorizations`
- **THEN** `guix pull` fails with an authentication error and does not update the profile
