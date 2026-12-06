# Spec Delta

## ADDED Requirements

### Requirement: Toolchain comparison against the GCC kernel
Before the Clang build ships, the repository SHALL record a comparison of the trimmed GCC kernel (baseline) and the Clang full LTO Zen 2 kernel under the measurement protocol, with environment, workload, N, raw values, median and p95 per metric.

#### Scenario: Published toolchain comparison
- **WHEN** the comparison is documented in `docs/results/`
- **THEN** it holds both kernels' values for kernel-bound benchmarks, boot time, idle battery power, kernel plus modules size and build time, each with method and N

#### Scenario: Same environment for both kernels
- **WHEN** the two kernels are measured
- **THEN** the results file records the same machine state for both (AC or battery, dock, brightness, services) or names every difference

### Requirement: Optimizations ship only with a measured benefit
`-march=znver2` and full LTO SHALL each ship only if the comparison shows a benefit beyond run-to-run noise on at least one recorded metric and no metric regresses beyond noise; otherwise that optimization is removed before shipping.

#### Scenario: No benefit from Zen 2 code generation
- **WHEN** the kernel with `-march=znver2` shows no difference beyond noise from the same build without it
- **THEN** the package stops passing `-march=znver2` and the results file records why

#### Scenario: Regression
- **WHEN** a metric is worse than the baseline beyond noise
- **THEN** the optimization responsible is not shipped until the regression is explained, and the results file records it

### Requirement: Build time stays within the limit
The Clang full LTO build's measured median build time SHALL stay within the existing 3-hour limit, and its increase over the GCC build SHALL be recorded.

#### Scenario: Full LTO build time measured
- **WHEN** the package is built N=3 times from scratch with the documented core count
- **THEN** the results file records the median, p95 and the difference from the GCC build, and a median over 3 hours is reported as a failure
