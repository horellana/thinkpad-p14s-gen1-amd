# Spec Delta

## Purpose

Define the Guix package that builds the vanilla kernel.org Linux kernel with the ThinkPad P14s Gen 1 AMD's own configuration.

## ADDED Requirements

### Requirement: Vanilla kernel.org source
The package SHALL build the official kernel.org `linux-<version>.tar.xz` tarball, without deblobbing or patches, with a sha256 hash pinned in the package definition.

#### Scenario: Source origin
- **WHEN** the package source is inspected (`guix build -S linux-thinkpad-p14s-gen1-amd`)
- **THEN** the downloaded tarball matches byte for byte the one published on kernel.org for that version

#### Scenario: Tampered hash
- **WHEN** the downloaded content does not match the pinned hash
- **THEN** the build fails before configuring the kernel

### Requirement: Package version matches the source
The package version SHALL equal the version of the tarball being built, regardless of the version of the Guix package whose build phases it inherits.

#### Scenario: Visible version
- **WHEN** `guix show linux-thinkpad-p14s-gen1-amd` runs
- **THEN** the version shown is the same as the kernel.org tarball the package uses

### Requirement: Running kernel identity
The built kernel SHALL report `<version>-p14s-gen1-amd` in `uname -r`.

#### Scenario: Boot with the custom kernel
- **WHEN** the system boots with this package as its kernel
- **THEN** `uname -r` returns the package version followed by `-p14s-gen1-amd`

### Requirement: Required options guaranteed
The build MUST fail if the final `.config` does not contain, with the expected value, every option in the versioned required-options list (LUKS/ext4/NVMe boot, amdgpu, iwlwifi, r8169, r8152, thinkpad_acpi, acpi-cpufreq, KVM AMD, overlay and Docker netfilter, Bluetooth, UVC, hibernation, among others).

#### Scenario: Required option missing
- **WHEN** the defconfig or `olddefconfig` leaves an option from the list disabled
- **THEN** the build fails in the configure phase naming the option and its expected value

#### Scenario: Complete configuration
- **WHEN** every option in the list has its expected value
- **THEN** the build continues without intervention

### Requirement: Package-defined initrd modules
The package SHALL declare its own default initrd module list, limited to what this laptop needs to boot (NVMe, dm-crypt, xHCI, USB HID) plus what Guix test VMs need (virtio, 9p, cirrus-qemu), and every module on that list MUST exist in the built kernel.

#### Scenario: Default operating system builds
- **WHEN** an `operating-system` that does not set `initrd-modules` uses this kernel and `guix system build` runs
- **THEN** the initrd builds without kernel-module-not-found errors

#### Scenario: Module list matches the kernel
- **WHEN** the package's initrd module list is compared with the kernel's configuration
- **THEN** every listed module is enabled as `m` or `y`

### Requirement: System boot with LUKS
A system configuration using this kernel with root on LUKS over NVMe and ext4 SHALL build with `guix system build`, including an initrd containing every module it requests.

#### Scenario: Buildable initrd
- **WHEN** `guix system build` runs with the system configuration pointing at this kernel
- **THEN** the build finishes without kernel-module-not-found errors
