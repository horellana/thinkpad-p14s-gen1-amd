# Spec Delta

## ADDED Requirements

### Requirement: Guest CPU model supports Zen 2
Both VM tests SHALL boot the kernel on a guest CPU model that provides the Zen 2 instruction set, never on QEMU's default CPU model.

#### Scenario: Guix System test CPU model
- **WHEN** the level B test starts its VM
- **THEN** the QEMU command line selects a CPU model with the Zen 2 instruction set (`EPYC-Rome` or `host`)

#### Scenario: Minimal initramfs test CPU model
- **WHEN** the level A test starts its VM
- **THEN** the QEMU command line selects `host` or a model with the Zen 2 instruction set

#### Scenario: Host lacks Zen 2
- **WHEN** the host CPU cannot provide the Zen 2 instruction set to the guest
- **THEN** the VM test skips with a message naming the missing CPU support, or fails when `VM_TESTS_REQUIRED=1`

### Requirement: Post-build proof of Zen 2 code generation
The post-build stage SHALL check that the built kernel image contains instructions that only a Zen 2 target emits (BMI2 such as `shlx`, `sarx`, `shrx`, `mulx`), and fail if it holds none.

#### Scenario: Zen 2 build
- **WHEN** the post-build stage inspects a kernel built with `-march=znver2`
- **THEN** it reports PASS with the count of BMI2 instructions found

#### Scenario: Generic build
- **WHEN** the post-build stage inspects a kernel built for generic x86-64
- **THEN** it reports FAIL saying no BMI2 instructions were found and the stage exits non-zero
