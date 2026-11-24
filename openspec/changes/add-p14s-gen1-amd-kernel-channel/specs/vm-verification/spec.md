# Spec Delta

## Purpose

Verify the kernel automatically under QEMU/KVM, both on its own with a minimal initramfs and as the kernel of a Guix System, and run every automated check through one pipeline.

## ADDED Requirements

### Requirement: Kernel boot test with a minimal initramfs
The repository SHALL provide an automated test that boots the built kernel under QEMU/KVM with a generated minimal initramfs, using only emulated devices whose drivers the kernel already ships (NVMe, xHCI with USB storage and USB network, serial console) and no virtio, and reports one `PASS`/`FAIL` line per check.

#### Scenario: Healthy kernel
- **WHEN** the test boots a correctly built kernel
- **THEN** it reports PASS for kernel release, LUKS plus ext4 on NVMe, LSM list without BTF, container networking and overlay, nested KVM, removable-media filesystems, USB storage and USB network, s2idle resume and hibernation resume, and exits 0

#### Scenario: Missing driver
- **WHEN** the kernel lacks a driver a check needs (e.g. no `dm_crypt`)
- **THEN** that check reports FAIL naming what was missing, the remaining checks still run, and the test exits non-zero

#### Scenario: Kernel does not boot
- **WHEN** the VM produces no result lines before the timeout
- **THEN** the test fails with a timeout message and the tail of the serial log

### Requirement: Guix System boot test
The repository SHALL provide a Guix system test that boots a Guix System using `linux-thinkpad-p14s-gen1-amd` in a VM and verifies the running kernel release, that Shepherd reaches its services, and that Docker runs a container offline.

#### Scenario: System boots with the custom kernel
- **WHEN** the system test runs
- **THEN** the guest reports `uname -r` ending in `-p14s-gen1-amd`, the Docker service is running and a container from a locally loaded image exits 0

### Requirement: Staged verification pipeline
The repository SHALL provide one command that runs the automated stages in a fixed order (unit, integration, slow, build, post-build, system build, VM level A, VM level B), stops at the first failing stage, names it, exits non-zero, and records the duration of each stage including the kernel build.

#### Scenario: Stage failure
- **WHEN** a stage fails
- **THEN** later stages do not run and the output names the failing stage

#### Scenario: Partial run
- **WHEN** the pipeline is started from or up to a named stage
- **THEN** only the stages in that range run

#### Scenario: Post-build checks
- **WHEN** the post-build stage runs on a built kernel
- **THEN** it verifies the package source tarball signature with the pinned kernel.org keyring and that the output contains `lib/modules/<version>-p14s-gen1-amd`
