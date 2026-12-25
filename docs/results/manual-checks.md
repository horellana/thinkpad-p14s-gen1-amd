# Manual checks on the laptop

Results for `docs/manual-checks.md`. Kernel `7.3.6-p14s-gen1-amd`, system
generation 110.

## 2026-12-06

Setup: the laptop on a Samsung ViewFinity monitor over USB-C (DisplayPort alt
mode plus the monitor's USB hub). On the hub: Ethernet (RTL8153), keyboard,
mouse, a USB SSD and the monitor's webcam. Wi-Fi connected; Sony Bluetooth
headphones paired by the user.

| Check | Result | Evidence |
|---|---|---|
| Display (internal panel and external monitor) | PASS | `card0-eDP-1` and `card0-DP-2` connected; the user saw no corruption |
| Wi-Fi (iwlwifi) | PASS (connects) | `wlp3s0` up with a DHCP address |
| Bluetooth (btusb) | PASS | `hci0` present; the user confirmed the headphones work; `guix shell bluez -- bluetoothctl list` lists `Controller 0C:7A:15:A2:C4:60 BlueZ [default]` (trimmed kernel, generation 113) |
| Onboard Ethernet (r8169) | not checked | no cable on the onboard ports |
| thinkpad_acpi keys | deferred | the user saw them work at a glance; not checked one by one |
| Webcam (uvcvideo) | PASS (monitor's USB webcam) | opened in Google Meet by the user; internal webcam not checked |
| acpi-cpufreq | PASS | driver `acpi-cpufreq`, governor schedutil (P-states 1.4/1.6/1.7 GHz plus boost). Mean of `scaling_cur_freq` over 16 CPUs, one sample each: idle 1748 MHz (1333–4181), after 10 s of one busy loop per CPU 2880 MHz (2877–2883), 5 s after the load 1423 MHz |
| No firmware load failures | PASS | no firmware, amdgpu error or r8152 error lines in `sudo dmesg`; smoke check firmware PASS on 2026-12-05 |
| Power on battery | not checked | |
| M10: RTL8153 listed and bound | PASS | `lsusb`: `0bda:8153`; `enp7s0f4u1u4u1` driver `r8152` |
| M10: interface comes up | PASS | operstate up, 1000 Mb/s, DHCP address |
| M10: ping gateway and 1.1.1.1 | PASS | 5/5 each, 0 % loss (avg 0.75 ms and 5.85 ms) |

Note: the USB SSD enumerates at 480M through the monitor's hub (the hub's
limit, not the kernel's).

Not done yet: M11 (s2idle three times), M14 (rollback), the unchecked items
above. Task 6.5 stays open.

## 2026-12-25, kernel 7.3.11 downloaded from CI, generation 117

| Check | Result | Evidence |
|---|---|---|
| Sound | PASS | confirmed by the user |
| Webcam and microphone | PASS | confirmed by the user; which webcam (internal or USB) was not recorded |
| Bluetooth | PASS | confirmed by the user; `hci0` present |
| Wi-Fi | PASS (connects) | `wlp3s0` up |
| USB Ethernet (r8152) | PASS (link) | `enp7s0f4u1u4u1` up |
| Suspend and resume (M11) | PASS once, not the three times M11 asks for | `loginctl suspend`; `suspend_stats/success` 1, `fail` 0; 4 s asleep, 3.3 s of them in hardware sleep; Wi-Fi, USB Ethernet, Bluetooth controller and external monitor present afterwards, ping without loss |
