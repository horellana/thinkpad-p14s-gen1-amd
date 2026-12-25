# Booting the kernel without KVM

2026-12-25, kernel 7.3.11 (GCC, the published one),
`VM_A_ACCEL=tcg scripts/vm/run-level-a.sh`.

| | Laptop | Hosted runner (`ubuntu-24.04`) |
|---|---|---|
| Time of the script | 126 s | 144 s |
| Checks passed | 10 of 10 | 10 of 10 |

Runner: run 51863176191, in a throwaway branch, Intel Xeon Platinum 8573C. It had
`/dev/kvm`, but its CPU is not the laptop's, so the guest was emulated anyway
(`-accel tcg -cpu max`). Installing Guix took 107 s and fetching the tools 13 s.

The checks: kernel-release, luks-ext4-nvme, lsm-no-btf, containers, nested-kvm,
removable-fs, usb-storage, usb-net, s2idle-resume, hibernate-resume.

Not tried: a kernel built with `-march=znver2`. The emulated CPU lacks `clzero`.
