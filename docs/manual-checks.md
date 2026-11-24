# Manual checks

Checks that `scripts/smoke-check.sh` cannot automate. Run them on the machine
booted with `linux-thinkpad-p14s-gen1-amd`, after the smoke check passes
(`scripts/smoke-check.sh` exits 0). Mark each item with the date and the kernel
(`uname -r`) in the results.

## M10. USB dock (RTL8153 Ethernet and ASM1153 disk)

Dock: hub `0a05:7211`, RTL8153 (`r8152`), ASM1153 (`uas`), webcam, HID
receivers. Connect the dock after boot, then:

Ethernet:

- [ ] `lsusb` lists the RTL8153; `lsmod` (or `modules.builtin`) shows `r8152`
  (or `cdc_ether`) bound to it.
- [ ] `ip link` shows a new Ethernet interface, and it comes up with a cable
  connected.
- [ ] `ping -c 5 <gateway>` and `ping -c 5 1.1.1.1` report 0% loss.

ASM1153 disk:

- [ ] `lsusb -t` shows the bridge with driver `uas` (not `usb-storage`) and
  `lsblk` shows the disk.
- [ ] Mount a scratch filesystem on it, write a file (e.g. 256 MiB from
  `/dev/urandom`), `sync`, unmount, mount again, and `sha256sum` before and
  after is identical.
- [ ] No I/O or `uas` errors in `sudo dmesg` during the test.

Pass: every item holds. Fail: any item does not; record the `dmesg` lines and
add the missing module to `keep-modules.list` if it is a module.

## M11. s2idle suspend and resume, three times

Only `s2idle` exists on this machine (`cat /sys/power/mem_sleep`). Hibernation
is not applicable until the system is configured with `resume=`; it is a
separate change.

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

Hibernation: N/A for now. When `resume=` is configured, add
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
