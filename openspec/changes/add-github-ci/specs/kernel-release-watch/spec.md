## Purpose

Tell the maintainer, through GitHub issues, when kernel.org publishes a newer
stable kernel of the packaged series or a newer stable series, without
changing the repository.

## ADDED Requirements

### Requirement: Daily check against kernel.org

The release watch SHALL run once a day and on manual trigger. It SHALL read
kernel.org's `releases.json` with an explicit timeout and compare it with
`%linux-version` in `linux.scm` on `master`.

#### Scenario: Scheduled run
- **WHEN** the daily schedule fires
- **THEN** the watch reads `releases.json` and the packaged version from `master`

#### Scenario: kernel.org unreachable
- **WHEN** `releases.json` cannot be fetched within the timeout
- **THEN** the run fails with an error naming the URL and opens no issue

#### Scenario: Unexpected format
- **WHEN** `releases.json` has no parsable stable releases
- **THEN** the run fails with a clear error and opens no issue

### Requirement: Issue for a newer release of the packaged series

When `releases.json` lists a release of the packaged `x.y` series newer than
`%linux-version`, the watch SHALL ensure an open issue titled
`linux <x.y.z> available` exists, where `<x.y.z>` is the newest such release.

#### Scenario: New stable release in the series
- **WHEN** the packaged version is 7.3.6 and `releases.json` lists 7.3.7
- **THEN** an open issue titled `linux 7.3.7 available` exists after the run

#### Scenario: Already up to date
- **WHEN** the newest release of the packaged series equals `%linux-version`
- **THEN** no issue is opened for the series

### Requirement: Separate issue for a newer stable series

When `releases.json` lists a stable or longterm series newer than the packaged
`x.y` series, the watch SHALL ensure an open issue titled
`linux series <a.b> available` exists for the newest such series, separate
from any issue about the packaged series.

#### Scenario: New series released
- **WHEN** the packaged version is 7.3.6 and `releases.json` lists stable 7.4.1
- **THEN** an open issue titled `linux series 7.4 available` exists after the run

#### Scenario: Mainline release candidate only
- **WHEN** the only newer version in `releases.json` is a mainline release candidate
- **THEN** no series issue is opened

#### Scenario: Packaged series end of life
- **WHEN** the packaged series is marked end of life or is no longer listed
- **THEN** the series issue for the newest series says that the packaged series is end of life or unlisted

### Requirement: No duplicate issues

The watch SHALL NOT open an issue when an issue with exactly the same title
already exists, whether open or closed. Closing an issue without updating
records the decision to skip that release or series.

#### Scenario: Repeated daily runs
- **WHEN** the watch runs on two consecutive days and no new release appeared in between
- **THEN** exactly one issue with that title exists

#### Scenario: Release skipped by the maintainer
- **WHEN** the issue `linux 7.3.7 available` was closed and 7.3.7 is still the newest release of the series
- **THEN** the watch opens no issue

#### Scenario: Similar title
- **WHEN** an issue titled `linux 7.3.70 available` exists and 7.3.7 is the newest release
- **THEN** the watch opens `linux 7.3.7 available`

### Requirement: Watch never changes the repository

The watch SHALL only read the repository and create issues. It SHALL NOT run
`update-linux.sh`, download kernel sources, push, or create commits, branches
or pull requests.

#### Scenario: New release found
- **WHEN** the watch opens an issue for a new release
- **THEN** the repository's branches and files are unchanged
