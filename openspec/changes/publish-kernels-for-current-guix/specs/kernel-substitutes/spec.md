# Spec Delta

## ADDED Requirements

### Requirement: The packaged kernel is offered for the newest Guix

At least every six hours, and after an automatic kernel update, CI SHALL compute the packaged kernel's store path with the newest
commit of Guix's main branch. If the site does not offer that path, CI SHALL build,
confirm, sign and publish it.

#### Scenario: Guix did not change the recipe
- **WHEN** the newest Guix gives a store path that the site offers
- **THEN** nothing is built or published

#### Scenario: Guix changed the compiler
- **WHEN** the newest Guix gives a store path that the site does not offer
- **THEN** the site offers it after the run, besides the one for CI's pinned Guix

#### Scenario: Kernel does not build with the newest Guix
- **WHEN** that build fails
- **THEN** the published site does not change and the run fails

### Requirement: Guix is authenticated before it is used

CI SHALL authenticate the newest Guix from its channel introduction before it computes
or builds anything with it.

#### Scenario: Commit does not authenticate
- **WHEN** the newest commit is not signed by an authorized key of Guix
- **THEN** the run fails and nothing is built with it

### Requirement: Current kernels are not displaced

When the site is full, it SHALL keep the kernel being published and the one for CI's
pinned Guix, and SHALL drop lower versions before higher ones.

#### Scenario: Site is full
- **WHEN** a kernel is added and the site already holds its maximum
- **THEN** a kernel of the lowest version is dropped, the earliest published first

#### Scenario: A delayed run publishes an older version
- **WHEN** a run that started before a kernel update publishes after it
- **THEN** the updated kernel stays on the site
