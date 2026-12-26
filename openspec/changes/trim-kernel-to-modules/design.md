# Design

## Context

`regenerate-defconfig.sh` runs `localmodconfig` on Guix's configuration. That removes
modules that were never loaded, but leaves every built-in option. The list of loaded
modules cannot show a built-in driver, so today there is no evidence of which ones are
used.

Measured on 7.3.11: image 14.7 MB, 302 modules with 15 MB, 189 loaded, 19.6 MB of
kernel code in memory, 290 built-in components that could name a module.

## Goals / Non-Goals

**Goals:** less code loaded and less code that can be attacked; faster builds; every
exception written down.

**Non-Goals:** freeing noticeable memory. All the kernel's code is under 0.1 % of this
laptop's 32 GB.

## Decisions

### D1. Two steps, with evidence in between

1. **Everything as modules.** `yes2modconfig`, a target of the kernel itself, turns
   every built-in option that can be a module into one. Nothing is removed yet.
2. **Remove what was not used.** With that kernel, `modprobed-db` sees the drivers that
   used to be hidden. After some days of normal use, `localmodconfig` removes the rest.

Removing by hand from the start was rejected: many of the 290 names do not say whether
the laptop needs them.

### D2. What stays built in

`builtin-options.list`, at the repository root, one `NAME reason` per line (the name
without `CONFIG_`). A trial on the real 7.3.11 source converts 201 options, but doing it
without exceptions would lose the screen that asks for the disk passphrase, firmware
loading and shell scripts. The list starts with:

| Option | Why |
|---|---|
| `EXT4_FS` | the root file system; Guix's initrd loads no module for it |
| `CRYPTO_XTS` | opens the encrypted root in the initrd, where nothing loads it on demand |
| `BINFMT_SCRIPT` | runs `#!` scripts; the kernel never asks for this module by itself |
| `FW_LOADER` | Guix sets the firmware directory at boot, only if the loader is already there |
| `FB` | keeps `FB_EFI`, the console that shows the passphrase prompt |
| `SERIO_I8042`, `KEYBOARD_ATKBD` | the laptop's keyboard, needed to type the passphrase; `i8042` options are on the kernel command line |
| `SERIAL_8250` | the serial console of the VM tests |
| `TCP_CONG_CUBIC` | as a module, the default would silently become Reno |
| `I2C` | `ACPI_I2C_OPREGION`: firmware code that uses I2C devices |
| `HWMON` | keeps battery and thermal sensors in `sensors` |
| `MQ_IOSCHED_DEADLINE` | the default scheduler of USB and SATA disks; as a module they would silently get none |
| `I2C_CHARDEV`, `DMABUF_HEAPS_SYSTEM` | `/dev/i2c-*` and `/dev/dma_heap/system`; nothing loads these modules on demand |

`nvme`, `xhci_pci` and `dm-crypt` are modules, already named for the initrd.
`acpi-cpufreq` also becomes a module; its hardware loads it.

The last three came from checking every converted module for a way to load by itself: an
alias, a dependent module or a request in the kernel's code. Two useful ones have none
and stay modules, loaded by hand: `configs` (`/proc/config.gz`) and `sg` (`/dev/sg*`, for
CD writing and `sg_*` tools; building it in would force the whole SCSI layer in).

With that list 7.3.11 has 2,133 options built in (from 2,301) and 463 modules (from 303).
Options that something else forces to be built in, such as `BLK_DEV_BSG_COMMON`, are not
listed: they cannot be modules. Eight sub-options that only exist when their parent is
built in disappear: `PROC_EVENTS`, `MD_AUTODETECT`, `PCI_NPEM`, `INTEL_SOC_PMIC`,
`INTEL_SOC_PMIC_CHTWC`, `PWM_CRC`, `SERIAL_DEV_CTRL_TTYPORT` and
`SERIAL_SCCNXP_CONSOLE`. No driver of this laptop is among them.

### D2a. One script does the conversion

`scripts/modules-by-default.sh SOURCE_DIR` converts `SOURCE_DIR/.config` in place:
`olddefconfig`; `yes2modconfig`; the options it turned into modules and then the list are
put over the previous configuration (so that sub-options of a listed option survive);
`olddefconfig`. It fails naming a listed option that does not end built in, which covers
a name that does not exist, and a line without a reason. Running it twice changes
nothing, and that is the test of the committed defconfig.

- `regenerate-defconfig.sh` runs it on the base before `localmodconfig`, so that unused
  drivers that were built in are removed too, and `trim.config` still has the last word.
  It converts again after `trim.config`, and merges that file once more: a cut can free
  options that were forced to be built in (Guix's `IMA` forces the TPM drivers).
  `--keep-unused` skips `localmodconfig`; step 1 uses it with today's defconfig as base.
- `update-linux.sh` runs it when a new series regenerates the defconfig. Otherwise a new
  driver that Linux builds in by default would fail the test and stop the automatic
  update for no good reason.

### D2b. The level A test loads modules like a real system

Its guest has no udev. It loads what each check needs by name today. Before sleeping it
also needs `rtc_cmos`, the clock that wakes it, and `button`, for the runner's power key.

### D3. Options that cannot be modules

They are removed in groups, one commit each, so that a problem can be traced:

1. Hypervisors that run this system as a guest, except KVM, which the VM tests use.
2. Intel and other processors and chipsets.
3. Buses and devices of servers, tablets and Chromebooks.
4. Kernel debugging and tracing.
5. Old interfaces.

Not removed without asking: 32-bit programs (Steam and Wine need them), function tracing
and `BPF` (diagnostic tools), and hibernation. Security protections are never cut for
size.

### D4. Limits

A file holds the largest allowed number of built-in options and modules, set to the
result plus a small margin. Automatic updates to a new series stop when it is exceeded,
like for a lost option.

### D5. Tested on the laptop before it is published

VM tests do not have the laptop's hardware. Each step is built, started by the
maintainer and checked by hand, with the previous generation as the way back.

## Risks / Trade-offs

- [The laptop does not boot] -> the previous generation in the boot menu; VM level A and
  B run first.
- [Something used once a year is missing] -> `keep-modules.list`; the maintainer reviews
  the list of what is removed before step 2.
- [A module does not load by itself] -> manual checks; the option returns to the list.
- [Boot could take longer with more modules] -> measured with `scripts/measure.sh`, if
  it is merged by then.

## Migration Plan

Step 1 is published as its own kernel. Step 2 follows after the days of use. Rollback:
revert the defconfig commit.

It does not depend on the CI changes, but `reuse-built-kernels` makes its iterations
cheaper. D4 needs `publish-kernel-updates-automatically` only to stop the updates.
