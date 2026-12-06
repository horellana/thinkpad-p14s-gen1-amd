# Spec Delta

## ADDED Requirements

### Requirement: Pinned Clang/LLVM toolchain
The package SHALL build the kernel and its modules with Clang, LLD and the LLVM binary utilities of one Clang major version named in the package definition, and never with GCC. The kernel's own configuration MUST record that toolchain.

#### Scenario: Toolchain recorded in the running kernel
- **WHEN** the system runs the built kernel and `/proc/config.gz` is inspected
- **THEN** `CONFIG_CC_IS_CLANG=y`, `CONFIG_LD_IS_LLD=y` and `CONFIG_CC_VERSION_TEXT` names the pinned Clang major version

#### Scenario: Toolchain in the kernel banner
- **WHEN** `/proc/version` is read on the running kernel
- **THEN** it names clang and LLD, not gcc or GNU ld

#### Scenario: Kernel bump keeps the toolchain
- **WHEN** `update-linux.sh` moves the package to a new kernel version
- **THEN** the Clang major version in the package definition is unchanged

### Requirement: Toolchain options are required
The required-options list SHALL include `CONFIG_CC_IS_CLANG=y`, `CONFIG_LD_IS_LLD=y` and `CONFIG_LTO_CLANG_FULL=y`, so a build whose configure phase did not see the Clang toolchain fails before compiling.

#### Scenario: Configured with the wrong compiler
- **WHEN** the configure phase evaluates the defconfig with GCC instead of Clang
- **THEN** the build fails in the configure phase naming `CONFIG_CC_IS_CLANG`, `CONFIG_LD_IS_LLD` and `CONFIG_LTO_CLANG_FULL` with their expected values

### Requirement: Zen 2 code generation
The package SHALL compile the kernel and its modules for the Zen 2 instruction set (`-march=znver2`) and MUST NOT use `-march=native` or the `X86_NATIVE_CPU` option, so the result does not depend on the build host's CPU.

#### Scenario: Build on a different host CPU
- **WHEN** the same channel commit is built on two hosts with different CPUs
- **THEN** both builds compile for `znver2` and neither enables `CONFIG_X86_NATIVE_CPU`

#### Scenario: Native CPU option excluded
- **WHEN** the built kernel's `.config` is inspected
- **THEN** `CONFIG_X86_NATIVE_CPU` is not enabled

### Requirement: Out-of-tree modules are unsupported
The package SHALL document that out-of-tree modules are not supported and that one built against it needs `LLVM=1` and the pinned Clang major version.

#### Scenario: Documentation consulted
- **WHEN** a user reads the package documentation about kernel modules
- **THEN** it states that out-of-tree modules are unsupported and names `LLVM=1` and the pinned Clang major version as what such a module would need
