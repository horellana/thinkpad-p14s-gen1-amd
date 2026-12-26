# Everything as modules: before and after

Change `trim-kernel-to-modules`. Kernel 7.3.11, GCC, laptop ThinkPad P14s Gen 1 AMD
(Ryzen 7 PRO 4750U, 30 GB of RAM).

## Before

Measured on 2026-12-25 on the published kernel
(`8z3q2lida9f87xhh2bkdh8xqxfq089c6`), running on the laptop.

| What | Value | How |
|---|---|---|
| Options built in / as modules | 2301 / 303 | lines `=y` / `=m` of the defconfig expanded with `make olddefconfig` |
| `bzImage` | 14,706,176 bytes | `du -sbL` |
| `lib/modules` | 14,480,656 bytes, 302 modules | `du -sbL`, `find -name '*.ko*'` |
| Modules loaded | 189, 36,499,456 bytes | `lsmod`, 7.5 hours after the boot, in normal use |
| Kernel code in memory | 19,608 KiB | `Memory:` line of `dmesg` |
| Read-only data / read-write data / init | 8312 / 3092 / 4120 KiB | the same line |
| Kernel start to `/init` | 0.88 s | `Run /init as init process` in `dmesg`, N=1 |
| Build phase | 1164 s and 2017 s | two hosted runners, `ci-kernel-build.md`, N=2 |

One boot and two builds on different machines are not enough for a speed claim.
`init` memory is freed after the start.

## After, not started on the laptop yet

Measured on 2026-12-26 on the kernel of commit 1e6ec3d
(`hvf44snh4rr8gi9kr3kbma2i0179mbss`), built on the laptop.

| What | Before | After |
|---|---|---|
| Options built in / as modules | 2301 / 303 | 2133 / 463 |
| `bzImage` | 14,706,176 bytes | 12,432,896 bytes |
| `lib/modules` | 14,480,656 bytes, 302 modules | 17,494,517 bytes, 462 modules |
| Kernel code (`_text` to `_etext` in `System.map`) | 20,079,528 bytes | 17,358,632 bytes |
| Whole build on the laptop, 10 cores | not measured | 851 s, N=1, tests running at the same time |

`verify.sh` passed `post-build`, `vm-a` (ten checks) and `vm-b` with this kernel. The
loaded modules, the boot time and the memory in use need the laptop (task 1.5).
