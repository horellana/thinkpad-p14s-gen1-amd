# Spec Delta

## ADDED Requirements

### Requirement: Full LTO in the configuration
The defconfig SHALL enable Clang full LTO (`CONFIG_LTO_CLANG_FULL=y`) and MUST NOT enable ThinLTO (`CONFIG_LTO_CLANG_THIN`).

#### Scenario: LTO mode in the built kernel
- **WHEN** the built kernel's `.config` is inspected
- **THEN** `CONFIG_LTO_CLANG_FULL=y` and `CONFIG_LTO_CLANG_THIN` is not enabled

### Requirement: Toolchain-dependent options survive regeneration
Every tool that evaluates the kernel configuration (defconfig regeneration and the series-jump `olddefconfig` in the update script) SHALL evaluate it with the package's Clang/LLVM toolchain, so options that depend on Clang are kept.

#### Scenario: Regeneration keeps full LTO
- **WHEN** the defconfig is regenerated from a modprobed-db list
- **THEN** the regenerated defconfig still produces `CONFIG_LTO_CLANG_FULL=y` after `olddefconfig`

#### Scenario: Series jump keeps full LTO
- **WHEN** the update script adapts the defconfig to a new kernel series
- **THEN** the updated defconfig still produces `CONFIG_LTO_CLANG_FULL=y` and the build's required-options check passes

#### Scenario: Toolchain unavailable to the tool
- **WHEN** a configuration tool cannot find the Clang toolchain
- **THEN** it fails with a message naming the missing tool and writes no defconfig
