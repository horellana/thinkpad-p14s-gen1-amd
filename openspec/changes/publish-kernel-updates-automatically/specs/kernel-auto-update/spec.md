# Spec Delta

## Purpose

Takes new stable kernel releases from kernel.org to the channel, built and signed,
without manual steps, and stops with an issue when a person has to decide.

## ADDED Requirements

### Requirement: New releases of the packaged series are taken daily

Once a day and on manual start, CI SHALL compare kernel.org's stable releases with the
packaged version and take the newest release of the packaged series.

#### Scenario: New point release
- **WHEN** 7.3.11 is packaged and kernel.org lists stable 7.3.12
- **THEN** 7.3.12 is prepared, tested, built, published and pushed to `master` without manual steps

#### Scenario: Nothing new
- **WHEN** the packaged version is the newest one to take
- **THEN** the run ends without building anything

#### Scenario: kernel.org does not answer
- **WHEN** the release list cannot be fetched or parsed
- **THEN** the run fails and nothing changes

### Requirement: New stable series are taken

CI SHALL move to the newest stable series once it has a point release, or as soon as
it is stable if the packaged series has reached its end of life. It SHALL NOT take
release candidates or move to an older series.

#### Scenario: First point release of a series
- **WHEN** 7.3 is packaged and kernel.org lists stable 7.4.1
- **THEN** the next update is to 7.4.1

#### Scenario: Series just released
- **WHEN** 7.4 is stable, has no point release and 7.3 is still maintained
- **THEN** updates stay in 7.3

#### Scenario: Packaged series ended
- **WHEN** 7.3 is marked end of life or no longer listed and 7.4 is stable
- **THEN** the next update is to 7.4

#### Scenario: New series fails
- **WHEN** the update to 7.4.1 failed and 7.3.13 is released
- **THEN** 7.3.13 is taken, and 7.4.1 is tried again when no release of 7.3 is pending

### Requirement: A series that would lose an option stops

CI SHALL NOT move to a series in which an option that the repository's kernel
configuration enables is missing or disabled, unless the repository lists that option
as one that may be lost.

#### Scenario: Option disappears
- **WHEN** the new series no longer has an option that the configuration enables
- **THEN** the series is not taken, an issue lists the lost options, and releases of the packaged series are still taken

#### Scenario: Loss accepted
- **WHEN** the maintainer adds the option to the list of accepted losses
- **THEN** the next run takes the series

### Requirement: The channel advances only after the kernel is published

CI SHALL push an update to `master` only after its tests passed, its kernel was
confirmed by a second build, and the site offers that kernel.

#### Scenario: Pull during an update
- **WHEN** a user runs `guix pull` while an update is being built
- **THEN** the channel still names the previous version, whose kernel is published

#### Scenario: Any step fails
- **WHEN** a test, a build, the confirmation or the publication fails
- **THEN** `master` does not change

### Requirement: Automatic commits change only the kernel version

The bot's key SHALL sign only commits that change the kernel's version and source hash
and add its kernel.org signature, plus the kernel configuration on a series change.

#### Scenario: Update touches another file
- **WHEN** the prepared update changes anything else
- **THEN** it is not signed and the run fails

### Requirement: Automatic updates can be paused and releases skipped

The maintainer SHALL be able to pause automatic updates, and to skip a version so that
it is not taken again after a revert.

#### Scenario: Bad release
- **WHEN** the maintainer reverts to 7.3.12 and lists 7.3.13 as skipped
- **THEN** the next update is 7.3.14 or later

### Requirement: A stopped update is reported once

When an update cannot be completed, CI SHALL open one issue naming the version, the
failed step and the run. It SHALL say so if the packaged series has reached its end of
life.

#### Scenario: Same failure on the next day
- **WHEN** the same version fails again
- **THEN** no second issue is opened

#### Scenario: Update succeeds later
- **WHEN** that version or a newer one is taken
- **THEN** the issue is closed
