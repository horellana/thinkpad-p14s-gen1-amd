# Spec Delta

## Purpose

Check on the real hardware that the custom kernel works and measure its effect against nonguix's kernel, so no improvement is claimed without numbers.

## ADDED Requirements

### Requirement: Post-boot smoke checks
The repository SHALL include a smoke-check script that, run after booting the custom kernel, reports pass/fail for each check and exits with a non-zero code if any check fails.

#### Scenario: Correct kernel
- **WHEN** the system booted `linux-thinkpad-p14s-gen1-amd` and everything works
- **THEN** the script confirms `uname -r` ends in `-p14s-gen1-amd`, no firmware load failures in the kernel log, expected modules loaded (amdgpu, iwlwifi, r8169, btusb, thinkpad_acpi, uvcvideo, counting built-in ones), `acpi-cpufreq` as the active cpufreq driver, and exits with code 0

#### Scenario: Docker check not requested
- **WHEN** `SMOKE_DOCKER_IMAGE` is unset
- **THEN** the script reports `SKIP docker` with the reason, starts no container, and the skip does not change the exit code

#### Scenario: Docker check requested
- **WHEN** `SMOKE_DOCKER_IMAGE` names a locally loaded image
- **THEN** the script runs it offline (`--network none`, never pulled), and a container that does not exit 0 fails the check and the exit code

#### Scenario: Firmware not loaded
- **WHEN** the kernel log contains a firmware load failure
- **THEN** the script marks that check as failed and exits with a non-zero code

#### Scenario: Tolerated firmware fallback
- **WHEN** the only firmware load failures in the kernel log match the versioned list of tolerated patterns (e.g. iwlwifi probing newer API files before loading an older one)
- **THEN** the firmware check passes

#### Scenario: Kernel log unreadable
- **WHEN** the script cannot read the kernel log (e.g. privilege denied)
- **THEN** the firmware check fails with the reason and never passes on an empty log

#### Scenario: Wrong kernel
- **WHEN** the system booted a different kernel
- **THEN** the script fails on the first check, reporting the `uname -r` it found, and still runs and reports the remaining checks

### Requirement: Documented manual checks
Checks the script cannot automate (s2idle suspend and resume, hibernation with `echo disk > /sys/power/state` once the system is configured for it, USB dock with r8152 and USB storage) SHALL be documented as a checklist with a pass criterion for each.

#### Scenario: Dock checklist
- **WHEN** the USB dock is connected after booting the custom kernel
- **THEN** the checklist explains how to confirm the RTL8153 Ethernet and the ASM1153 bridge disk appear and work

### Requirement: Measurement protocol with a baseline
Any performance claim SHALL rest on the repository's measurement protocol, which records environment, workload, number of runs, median and p95 for build time, boot time, idle battery power draw, and kernel plus modules size, for nonguix's kernel (baseline) and the custom one.

#### Scenario: Published comparison
- **WHEN** the result of a comparison is documented
- **THEN** it includes the values for both kernels with the method and number of runs used

#### Scenario: Build-time limit
- **WHEN** the package build time is measured on this machine
- **THEN** the measured median is 3 hours or less; otherwise the result is reported as a failure
