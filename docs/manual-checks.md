# Manual checks

Only what the VM tests cannot cover: real hardware and the boot loader. Run
them on the machine booted with `linux-thinkpad-p14s-gen1-amd`, after the smoke
check passes (`sudo -v`, then `scripts/smoke-check.sh` exits 0; the Docker check is skipped
unless `SMOKE_DOCKER_IMAGE` names a local image). Mark each item with the date and the kernel
(`uname -r`) in the results.

## Covered by the VM tests instead

These are no longer manual. They run in `tests/vm` (`scripts/verify.sh` stages
`vm-a` and `vm-b`):

- USB storage and UAS: level A `usb-storage` (and `removable-fs`).
- Hibernation mechanics (write the image, resume): level A `hibernate-resume`.
- The LUKS-on-NVMe boot path: level A `luks-ext4-nvme`.
- Containers: level A `containers`, and level B (Docker runs a container from a
  local image on a Guix System).

## Hardware only

The VMs do not exercise these drivers or devices; check them by hand on the
laptop: amdgpu display, iwlwifi, r8169, btusb, thinkpad_acpi, uvcvideo,
firmware loading, acpi-cpufreq, r8152 dock Ethernet, real s2idle with amdgpu
resume, power behaviour, and rollback. The checks below cover them; items the
smoke check already reports (module loaded, firmware messages) are not repeated.

- [x] Display: amdgpu drives the internal panel and an external monitor on the
  dock, with no corruption. (2026-12-06, 7.3.6-p14s-gen1-amd; `docs/results/manual-checks.md`)
- [x] Wi-Fi (iwlwifi) connects; Bluetooth (btusb) lists an adapter in
  `guix shell bluez -- bluetoothctl list` (`bluez` is not in the system
  profile). (2026-12-06, 7.3.6-p14s-gen1-amd; `docs/results/manual-checks.md`)
- [ ] Onboard Ethernet (r8169) has link when a cable is connected.
- [ ] thinkpad_acpi: brightness, volume and mic-mute keys work; the webcam
  (uvcvideo) opens.
- [x] acpi-cpufreq: `cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_driver`
  names it, and frequencies change under load. (2026-12-06, 7.3.6-p14s-gen1-amd; `docs/results/manual-checks.md`)
- [x] No unexpected firmware load failures in `sudo dmesg`. (2026-12-06, 7.3.6-p14s-gen1-amd; `docs/results/manual-checks.md`)
- [ ] Power: on battery, no unusual drain or heat over a short idle period.

## Drivers as modules

For a kernel where every option that can be a module is one. VM tests do not
have the laptop's hardware. If it does not boot or a check fails, the way back is
the previous system generation in the GRUB menu.

At boot:

- [ ] The disk passphrase prompt is visible and the keyboard types into it.
- [ ] `findmnt /boot/efi` and `findmnt /sys/firmware/efi/efivars` print both mounts
  (their file systems are modules now, and a failed efivars mount is silent).

Right after boot, before plugging or starting anything:

- [ ] `lsmod` does not list `bridge`, `overlay`, `veth` or `usb_storage`,
  unless a service of the laptop, or udev for its hardware, loads them at boot.
  Note the ones that are loaded and why.

For each of the next three, run `lsmod` before and after, without any
`modprobe`:

- [ ] A USB disk: plug it in and mount it. It works, and `usb_storage` or `uas`,
  `sd_mod` and its file system's module appear (where not loaded already).
- [ ] A container (`docker run` of a local image): it runs with network, and
  modules such as `overlay`, `veth` and `bridge` appear.
- [ ] A virtual machine (QEMU with `-enable-kvm`): it starts. The
  processor itself makes `kvm` and `kvm_amd` load at boot, so they are listed
  before it too.

Power and sensors:

- [ ] `cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_driver` prints
  `acpi-cpufreq`, `lsmod` lists `acpi_cpufreq`, and frequencies change under
  load.
- [ ] The battery shows its charge (`/sys/class/power_supply/`).
- [ ] `guix shell lm-sensors -- sensors` shows the temperature sensors.

Pass: every item holds. Fail: record the `dmesg` lines and the module. A module
that does not load by itself goes back to `builtin-options.list` with its reason.

## M10. USB dock Ethernet (RTL8153)

Dock: hub `0a05:7211`, RTL8153 (`r8152`), webcam, HID receivers. The ASM1153
disk (`uas`) is covered by the level A `usb-storage` check. Connect the dock
after boot, then:

- [x] `lsusb` lists the RTL8153; `lsmod` (or `modules.builtin`) shows `r8152`
  (or `cdc_ether`) bound to it. (2026-12-06, 7.3.6-p14s-gen1-amd; `docs/results/manual-checks.md`)
- [x] `ip link` shows a new Ethernet interface, and it comes up with a cable
  connected. (2026-12-06, 7.3.6-p14s-gen1-amd; `docs/results/manual-checks.md`)
- [x] `ping -c 5 <gateway>` and `ping -c 5 1.1.1.1` report 0% loss. (2026-12-06, 7.3.6-p14s-gen1-amd; `docs/results/manual-checks.md`)

Pass: every item holds. Fail: any item does not; record the `dmesg` lines and
add the missing module to `keep-modules.list` if it is a module.

## M11. s2idle suspend and resume, three times

Only `s2idle` exists on this machine (`cat /sys/power/mem_sleep`). The VM
checks cover s2idle and hibernation mechanics in a guest; this check covers the
real hardware (amdgpu, iwlwifi, r8169). Hibernation on the laptop is not
applicable until the system is configured with `resume=`; it is a separate
change.

Repeat 3 times (use your usual suspend trigger, e.g. closing
the lid or the swayidle timeout):

- [ ] The machine suspends (power LED behaviour as usual) and resumes within a
  few seconds.
- [ ] After resume the display works with no corruption and no black screen
  (amdgpu).
- [ ] Wi-Fi reconnects without manual action (iwlwifi).
- [ ] Ethernet (onboard r8169, and the dock if connected) has link.
- [ ] No `amdgpu` ring timeout or resume failure in `sudo dmesg`.

Pass: all items on all 3 cycles. A failure on any cycle fails the check.

Hibernation on the laptop: N/A for now. When `resume=` is configured, add
`echo disk > /sys/power/state` as a check with the same shape (resumes, display,
Wi-Fi, Ethernet, no errors).

## M14. Rollback

Do not delete any generation until this has been exercised once and the custom
kernel is validated.

- [ ] Reboot and choose the previous system generation in the GRUB menu: it
  boots, `uname -r` shows the nonguix kernel (7.2.12 at the time of writing),
  and the session works.
- [ ] From the custom kernel, run `sudo guix system roll-back`, reboot: the
  system comes back on nonguix's kernel (`uname -r` and `readlink
  /run/booted-system/kernel/bzImage` agree).
- [ ] Reconfigure to the custom kernel again afterwards and confirm
  `scripts/smoke-check.sh` still passes.

Pass: both paths return to nonguix's kernel with a working system.
