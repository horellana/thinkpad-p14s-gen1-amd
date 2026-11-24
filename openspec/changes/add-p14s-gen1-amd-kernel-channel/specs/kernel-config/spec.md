# Spec Delta

## Purpose

Keep a kernel configuration trimmed to the ThinkPad P14s Gen 1 AMD hardware, versioned in the repository and reproducible across kernel versions.

## ADDED Requirements

### Requirement: Versioned defconfig as the only configuration source
The kernel configuration SHALL come exclusively from the repository's `p14s-gen1-amd.defconfig`; the build MUST NOT depend on the build machine or on configuration files from other channels.

#### Scenario: Reproducible build
- **WHEN** the same channel commit is built twice with the same `guix` channel revision
- **THEN** both builds produce the same `.config`

### Requirement: Regenerating the trim from real usage
The repository SHALL include a tool that regenerates the defconfig with `localmodconfig` from a list of used modules (e.g. modprobed-db) merged with a versioned list of always-kept modules.

#### Scenario: Keep-list module not used recently
- **WHEN** the defconfig is regenerated and a keep-list module (e.g. `exfat`) is absent from the used-modules list
- **THEN** the resulting defconfig keeps that module enabled

#### Scenario: Module neither used nor listed
- **WHEN** the defconfig is regenerated and a module appears in neither list
- **THEN** the resulting defconfig leaves it disabled

### Requirement: Security and debug content
The defconfig SHALL disable `DEBUG_INFO` (and therefore BTF), leave only Landlock and Yama as active LSMs (plus capability), and keep `HIBERNATION=y`.

#### Scenario: .config inspection
- **WHEN** the built kernel's `.config` is inspected
- **THEN** `CONFIG_DEBUG_INFO` is not enabled, `CONFIG_LSM` is `"landlock,yama"` and `CONFIG_HIBERNATION=y`

### Requirement: No drivers foreign to the model
The defconfig MUST NOT enable Intel or NVIDIA GPU drivers (`DRM_I915`, `DRM_XE`, `DRM_NOUVEAU`), the IPMI interface, or the amd-pstate driver (this model's firmware exposes no ACPI CPPC, so cpufreq uses `acpi-cpufreq`).

#### Scenario: Foreign drivers excluded
- **WHEN** the built kernel's `.config` is inspected
- **THEN** `DRM_I915`, `DRM_XE`, `DRM_NOUVEAU`, `IPMI_HANDLER` and `X86_AMD_PSTATE` are not enabled and `X86_ACPI_CPUFREQ=y`

### Requirement: VM test drivers as modules
The defconfig SHALL build the virtio PCI, block, network and console drivers, 9P over virtio and the Cirrus QEMU display driver as modules (=m), so the Guix System VM test can boot this kernel, without building them into the kernel image.

#### Scenario: VM drivers present as modules
- **WHEN** the built kernel's `.config` is inspected
- **THEN** `VIRTIO_PCI`, `VIRTIO_BLK`, `VIRTIO_NET`, `VIRTIO_CONSOLE`, `NET_9P`, `NET_9P_VIRTIO`, `9P_FS` and `DRM_CIRRUS_QEMU` are `m`

#### Scenario: VM drivers survive regeneration
- **WHEN** the defconfig is regenerated from a module list that contains none of the VM drivers
- **THEN** the regenerated defconfig still has them as `m`

### Requirement: Adapting to new versions
When the kernel version changes, the configuration SHALL be adapted with `olddefconfig` over the existing defconfig, and new options introduced by a series jump MUST be listed for review.

#### Scenario: Series jump
- **WHEN** the version moves from one series to another (e.g. 7.3.x to 7.4.y)
- **THEN** the updated defconfig is produced together with a list of the new symbols and the value `olddefconfig` assigned them
