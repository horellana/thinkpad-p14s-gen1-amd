# Comparison: nonguix `linux` vs `linux-thinkpad-p14s-gen1-amd`

**Partial (2026-12-06): size and configuration only.** Boot time, idle battery
power and build time of the nonguix kernel have not been measured with the
`docs/measurement.md` protocol yet (tasks 1.2 and 6.6), so this file makes no
performance claim.

## Kernels

| | nonguix | custom |
|---|---|---|
| Version | 7.2.12 | 7.3.6 (`-p14s-gen1-amd`) |
| Store item | `/gnu/store/srmi882w…-linux-7.2.12` | `/gnu/store/jvf44543…-linux-thinkpad-p14s-gen1-amd-7.3.6` |
| Configuration | nonguix's | starting defconfig (Guix 7.3 base plus `trim.config`; no `localmodconfig` yet, task 4.2) |

The versions differ, which also affects size and option counts.

## Method

- Configs: `scripts/extract-ikconfig` (from the 7.3.6 source tarball) on each
  `bzImage`; the custom one is identical to `/proc/config.gz` of the running
  kernel.
- Sizes: sum of regular-file sizes (symlinks not followed) under each store
  item, in MiB; N=1 (deterministic).
- Module count: files whose name contains `.ko` under `lib/modules`.

## Size

| Metric | nonguix 7.2.12 | custom 7.3.6 | Change |
|---|---|---|---|
| Store item total | 162.8 MiB | 114.6 MiB | −48.2 MiB (−30 %) |
| `bzImage` | 16.9 MiB | 14.3 MiB | −2.6 MiB |
| `lib/modules` | 133.6 MiB | 88.6 MiB | −45.0 MiB |
| Modules (`.ko`) | 6650 | 6677 | +27 |
| Options `=y` / `=m` | 3028 / 6468 | 2986 / 6494 | −42 / +26 |

Most of the size difference comes from dropping `DEBUG_INFO` and
`DEBUG_INFO_BTF`, not from fewer drivers; the module count only drops with the
`localmodconfig` trim (task 4.2).

## Configuration differences

| Option | nonguix | custom |
|---|---|---|
| `LSM` | `yama,loadpin,safesetid,integrity,apparmor,selinux,smack,tomoyo` | `landlock,yama` |
| `SECURITY_SELINUX`, `SECURITY_APPARMOR`, `SECURITY_TOMOYO` | y | not set |
| `DEBUG_INFO`, `DEBUG_INFO_BTF` | y | not set |
| `DRM_I915`, `DRM_XE`, `DRM_NOUVEAU` | m | not set |
| `IPMI_HANDLER` | m | not set |
| `X86_AMD_PSTATE` | y | not set (no ACPI CPPC on this model; `acpi-cpufreq`) |

Unchanged among the checked options: `DRM_AMDGPU=m`, `KVM_AMD=m`,
`HIBERNATION=y`, `PREEMPT_DYNAMIC=y`, `HZ=250`, schedutil default governor,
`ZSWAP`, `TRANSPARENT_HUGEPAGE`, `MITIGATION_RETPOLINE`,
`CC_OPTIMIZE_FOR_PERFORMANCE`, `INIT_ON_ALLOC_DEFAULT_ON`. Overall: 149 options
only in nonguix's config, 101 only in the custom one, 3 with different values.

## Boot time

Single observation, custom kernel only (2026-12-05, cold boot, generation 110):
`Run /init as init process` at 1.04 s in `dmesg`. No nonguix value under the
same method yet; not a comparison.

## Pending

Boot time (N=10 per kernel), idle battery power (N=5 per kernel) and build time
per `docs/measurement.md`; then this file replaces "Partial" with the full
comparison (task 6.6).
