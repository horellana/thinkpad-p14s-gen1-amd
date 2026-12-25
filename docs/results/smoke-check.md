# Smoke check on the laptop (tasks 6.4 and 6.7)

## 2026-12-05, after a cold reboot

- Kernel: `7.3.6-p14s-gen1-amd` (`/gnu/store/jvf44543…-linux-thinkpad-p14s-gen1-amd-7.3.6`)
- System generation 110 (`/gnu/store/ihwiwr4q…-system`), reconfigured with
  `guix time-machine -C channels.lock` (channel commit 4dbe3a4), with
  `(firmware (list linux-firmware wireless-regdb))`
- Channel pulled with `guix pull` from https://github.com/horellana/thinkpad-p14s-gen1-amd;
  commits up to 4dbe3a4 authenticated against the introduction 9c49ca2
- Command: `scripts/smoke-check.sh` (no `SMOKE_DOCKER_IMAGE`; dockerd is not
  part of this system), run 2 minutes after boot

```
PASS kernel-release
PASS firmware
PASS modules
PASS cpufreq
SKIP docker: SMOKE_DOCKER_IMAGE is not set
```

Exit status 0.

Before `wireless-regdb` (generation 109, same kernel) the firmware check failed
with `Direct firmware load for regulatory.db failed with error -2`; nonguix's
`linux-firmware` does not ship `regulatory.db`.

## 2026-12-25, kernel downloaded from CI's substitute site

- Kernel: `7.3.11-p14s-gen1-amd`
  (`/gnu/store/8z3q2lid…-linux-thinkpad-p14s-gen1-amd-7.3.11`), built and signed
  by GitHub Actions and downloaded by `guix system reconfigure`, not compiled on
  the laptop
- System generation 117, channel commit be17dbf, after a reboot
- Command: `sudo sh scripts/smoke-check.sh` (no `SMOKE_DOCKER_IMAGE`)

```
PASS kernel-release
PASS firmware
PASS modules
PASS cpufreq
SKIP docker: SMOKE_DOCKER_IMAGE is not set
```
