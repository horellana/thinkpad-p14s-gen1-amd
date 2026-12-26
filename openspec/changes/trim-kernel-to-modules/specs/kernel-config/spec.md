# Spec Delta

## ADDED Requirements

### Requirement: Modules by default

Every enabled feature that Linux can build as a module SHALL be a module, unless a list
in the repository names it as built in and says why.

#### Scenario: Feature without a reason to be built in
- **WHEN** the configuration builds in a feature that can be a module and is not listed
- **THEN** a test fails naming it

#### Scenario: Feature needed before modules can load
- **WHEN** the root file system is needed to load modules from it
- **THEN** its driver is listed as built in, with that reason

### Requirement: Unused drivers are not built

The trim SHALL apply to built-in drivers as it does to modules: a driver that this
laptop did not use and that the keep list does not name SHALL NOT be built.

#### Scenario: Driver for absent hardware
- **WHEN** the defconfig is regenerated
- **THEN** drivers such as those for Xen or RapidIO are neither built in nor modules

#### Scenario: Occasional hardware
- **WHEN** a module is in the keep list and was never seen loaded
- **THEN** it is built as a module

### Requirement: Modules load on demand

A module SHALL be loaded only when its hardware or feature is present or requested,
without manual steps. Modules that nothing can request by itself SHALL be either listed as
built in or documented as loaded by hand.

#### Scenario: USB disk plugged in
- **WHEN** a USB disk with a supported file system is connected and mounted
- **THEN** its drivers load by themselves

#### Scenario: Feature not used
- **WHEN** the laptop has started and no container or USB disk has been used
- **THEN** the modules that only those use are not loaded

### Requirement: The laptop keeps working

A smaller configuration SHALL pass the VM tests, the smoke check and the manual checks
before it is published.

#### Scenario: Cut breaks a feature
- **WHEN** a check that passed with the previous kernel fails
- **THEN** the option returns to the configuration and is recorded as needed

### Requirement: The kernel does not grow unnoticed

The number of built-in options and modules SHALL have limits in the repository, checked
in the tests.

#### Scenario: New series adds options
- **WHEN** an update makes the configuration exceed a limit
- **THEN** the check fails, naming the options that were added

#### Scenario: New series builds in a new driver
- **WHEN** an update to a new series enables, by default, a driver that can be a module
- **THEN** the updated configuration has it as a module and the update does not stop

## MODIFIED Requirements

### Requirement: No drivers foreign to the model
The defconfig MUST NOT enable Intel or NVIDIA GPU drivers (`DRM_I915`, `DRM_XE`, `DRM_NOUVEAU`), the IPMI interface, or the amd-pstate driver (this model's firmware exposes no ACPI CPPC, so cpufreq uses `acpi-cpufreq`).

#### Scenario: Foreign drivers excluded
- **WHEN** the built kernel's `.config` is inspected
- **THEN** `DRM_I915`, `DRM_XE`, `DRM_NOUVEAU`, `IPMI_HANDLER` and `X86_AMD_PSTATE` are not enabled and `X86_ACPI_CPUFREQ` is `m`
