# Collecting modules with modprobed-db

`scripts/regenerate-defconfig.sh` trims the kernel with `localmodconfig`. Its
input is the list of modules this machine actually loads, collected over weeks
with `modprobed-db`, plus the versioned `keep-modules.list`. The collection runs
in the user's guix-home, outside this repository.

## 1. Install

`modprobed-db` is in Guix (version 2.48 when this was written), module
`(gnu packages linux)`, which `~/.config/guix-home/home-config.scm` already
imports. Add the package to `my-utils-packages` in that file:

```scheme
(define my-utils-packages
  (list
   rsync
   ...
   modprobed-db
   ...))
```

Then `guix home reconfigure ~/.config/guix-home/home-config.scm` (the
`guix-home-update` alias does a `guix pull` first). This repository does not
edit that file.

## 2. Where the database lives

On the first run `modprobed-db` writes `~/.config/modprobed-db.conf` and
creates the database at `DBPATH` from that file, by default
`~/.config/modprobed.db` (one module name per line, hyphens already as
underscores). `DBPATH` must be a full path, not `$HOME`. Add modules you do not
want counted to the `IGNORE` array of the config file. The Arch-specific names
in the default `IGNORE` are harmless.

Commands (from `modprobed-db help`):

- `modprobed-db store`: add modules currently loaded (see `/proc/modules`) to
  the database.
- `modprobed-db storesilent`: same, quiet; use this one from a job.
- `modprobed-db list`: show the database.

`recall` and `rebuild` need sudo and are not needed here.

## 3. Run it periodically

The database only grows, and only with modules that were loaded at the moment
of the run, so run it often. Either by hand (`modprobed-db store` after using
something new), or from a home mcron job. The `home-mcron-service-type` service
in `home-config.scm` already has a `jobs` list; add an entry:

```scheme
#~(job
   '(next-minute (range 0 60 10))
   #$(file-append modprobed-db "/bin/modprobed-db storesilent")
   "modprobed-db-store")
```

This mcron entry was not applied or tested when this document was written. If
the job does nothing, check that it sees `HOME` (the config file is read from
`~/.config`); the manual command is enough.

## 4. What to exercise

A module is only recorded if it was loaded while `store` ran. For several weeks:

- Use the machine normally: Wi-Fi, Bluetooth audio, suspend, containers (Podman
  with the Docker socket), VMs (`kvm_amd`), cameras, external displays, USB
  storage, filesystems you mount (exfat, vfat, ntfs3, iso, udf).
- Collect with the USB dock connected and without it. Connected: r8152/
  cdc_ether (RTL8153), uas/usb_storage (ASM1153), the webcam and the HID
  receivers. Without it: the machine alone on battery. Do both, several times;
  modules loaded only on the dock would otherwise be trimmed.
- Run `modprobed-db store` right after plugging and using the dock, because
  the module may be unloaded later.

Modules that load rarely or only on demand go to `keep-modules.list` instead
(that list is the safety net; see design D4).

## 5. Feed the database to the defconfig

When the collection is long enough (task 4.2):

```sh
scripts/regenerate-defconfig.sh \
  --modules ~/.config/modprobed.db \
  --source <path to an unpacked kernel source tree>
```

The script merges the database with `keep-modules.list` (hyphens normalised to
underscores, deduplicated), runs `localmodconfig` on Guix's base configuration,
applies `trim.config`, and saves the result as the repository defconfig.
`--base <config>` overrides the base configuration (default: the newest
`<series>-x86_64.conf` Guix ships). Then run the tests and the build: the
required-options phase fails the build if a trim removed something needed.

Keep a copy of the database (for example `cp ~/.config/modprobed.db` next to
the commit message of the regeneration) so a regeneration can be reproduced.
