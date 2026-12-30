# kernel-substitutes Specification

## Purpose

Lets the ThinkPad download the kernel built in CI instead of compiling it, with
each kernel on `master` signed and published without manual steps.

## Requirements

### Requirement: The site explains itself

The site's root SHALL answer with an HTML page in English that says what the site
offers and for which machine, and links to the repository and its documentation.

#### Scenario: Visitor opens the site
- **WHEN** a person opens the site's root in a browser
- **THEN** a page describes the kernel, the laptop it is made for and the purpose of the site

### Requirement: The page lists the published kernels

The page SHALL list exactly the kernels the site offers, newest first, with version,
store path, content hash and download size, and the commit of the newest one.

#### Scenario: Second kernel published
- **WHEN** a kernel is published while the site keeps a previous one
- **THEN** the page lists both, the new one first

### Requirement: The page shows how to use the site and what it implies

The page SHALL show the server's URL, the public key, a Guix configuration fragment
and the command that tells whether the kernel would be downloaded. Next to them it
SHALL warn that authorizing the key trusts its holder with any package.

#### Scenario: Visitor wants to use the kernel
- **WHEN** a person reads the instructions
- **THEN** the warning appears before the key, and the URL and key are the ones Guix needs

### Requirement: The page is self-contained and safe

The page SHALL contain no script and load nothing from elsewhere. Values taken from
the previously published site SHALL be validated before they are shown.

#### Scenario: Previous site holds unexpected values
- **WHEN** the live site's data contains HTML or an unknown format
- **THEN** that kernel is dropped, as today, and none of its text reaches the page
