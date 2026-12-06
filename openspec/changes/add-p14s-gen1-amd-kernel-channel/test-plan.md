# Test plan — add-p14s-gen1-amd-kernel-channel

Produced by test-planner, open questions settled by the user (see design.md D11).
Everything (tests, messages, docs) is in English.

## Tooling

- Runner: `bats` (Guix, 1.11). Lint: `shellcheck`. Root `manifest.scm`: bats, bash,
  coreutils, findutils, grep, sed, gawk, diffutils, tar, xz, gzip, jq, curl, gnupg,
  git, shellcheck. Slow tests additionally: make, gcc-toolchain, flex, bison, bc,
  perl, elfutils, openssl, pkg-config (same manifest or `manifest-kernel.scm`).
- Unit: `guix shell --pure -m manifest.scm -- bats -r tests/unit` (no daemon, no network).
- Integration: `guix shell -m manifest.scm -- bats -r tests/integration --filter-tags '!slow'`
  (needs system `guix` + daemon, no network).
- Slow: `KERNEL_SOURCE_TARBALL=<path> guix shell -m manifest.scm -m manifest-kernel.scm -- bats -r tests/integration --filter-tags slow`
  (real kernel source; only `make *defconfig`/`localmodconfig`, never a compile; skip with a
  clear message when the variable is unset; never download).
- Every test: `LC_ALL=C`; private temp `HOME`, `GNUPGHOME`, `XDG_CACHE_HOME`, `TMPDIR`.
  Scripts use `command grep`. GPG test keys generated once per file in `setup_file`.

## Facts that shape cases

- `customize-linux` replaces `configure`: `modify-defconfig` → `make guix_defconfig` →
  `verify-config .config defconfig`. Our required-options phase runs after `configure`.
- Base 7.3-x86_64.conf has `CONFIG_JFS_FS=m`, `CONFIG_NILFS2_FS=m`, `CONFIG_EXFAT_FS=m`.
- kernel.org `linux-X.tar.sign` signs the uncompressed `.tar`.
- `dmesg_restrict=1` on this machine. cpufreq driver is `acpi-cpufreq` (no ACPI CPPC).
- On Guix, `modules.builtin` is at `/run/booted-system/kernel/lib/modules/<ver>/modules.builtin`.

## Interfaces the implementation must respect

A. `channel/thinkpad-p14s-gen1-amd/packages/linux.scm` has exactly one top-level
   `(define %linux-version "X.Y[.Z]")` and one `(define %linux-hash "<52-char nix-base32>")`;
   package `version`, origin `uri` and `sha256` derive from them. English header comment:
   only updated via `scripts/update-linux.sh`.

B. Required-options checker: `channel/thinkpad-p14s-gen1-amd/packages/aux-files/check-required-options.sh`,
   invoked as `bash <checker> <required-options.txt> <.config>` from a phase after `configure`.
   Data files in the same `aux-files/`: `required-options.txt`, `p14s-gen1-amd.defconfig`.
   List format: `CONFIG_X=value` exact match (`y` ≠ `m`; strings compared quoted as in
   `.config`); `CONFIG_X=n` = absent or `# CONFIG_X is not set`; `#` comments and blank
   lines ignored; anything else is an error. One stderr line per mismatch:
   `missing required option: CONFIG_X (expected V, found W|unset)`. Exit 0 all match,
   1 mismatches, 2 usage/format error.

C. `scripts/update-linux.sh`: repo root from `BASH_SOURCE`. Env overrides:
   `UPDATE_LINUX_RELEASES_URL` (default `https://www.kernel.org/releases.json`),
   `UPDATE_LINUX_MIRROR` (default `https://cdn.kernel.org/pub/linux/kernel`, script appends
   `/v<major>.x/linux-<ver>.tar.xz` and `.tar.sign`), `UPDATE_LINUX_KEYRING`
   (default `<repo>/keys/kernel-org.gpg`). Tools via `PATH` only: curl, gpgv/gpg, xz, tar,
   jq, guix, make, git. Signature verified on the decompressed `.tar`, only against
   `UPDATE_LINUX_KEYRING` (never the user's keyring). Every curl has `--max-time` and
   `--connect-timeout`. Downloads in `mktemp -d` under `$TMPDIR`, removed on exit.
   Series jump: `make olddefconfig`/`savedefconfig` via `guix shell <env> -- make ...`;
   new symbols printed to stdout only. Build: `guix build -L <repo>/channel linux-thinkpad-p14s-gen1-amd`.
   Exit 0 success/no change, 1 failure, 2 usage. `.scm` and defconfig written to temp files
   in the same directory and `mv`'d only after every check passed. Upstream older than the
   package: refuse, exit 1, no changes. Failed validation build: keep updated files, exit 1.

D. `scripts/regenerate-defconfig.sh --modules <modprobed-db file> --source <kernel tree> [--base <config>]`:
   base default = newest Guix `<series>-x86_64.conf`. Builds an lsmod-format list from
   modprobed-db ∪ `keep-modules.list` (hyphens normalised to underscores, deduplicated),
   copies base to `.config`, runs `make LSMOD=<file> localmodconfig`, merges the versioned
   `trim.config` fragment, `make olddefconfig`, `make savedefconfig`, moves the result over
   the repo defconfig. `make` via `PATH`. `keep-modules.list` and `trim.config` live at repo root.

E. `scripts/smoke-check.sh`: commands via `PATH`: `uname`, `sudo` (used only as
   `sudo dmesg`), `lsmod`, `docker`. Env overrides: `SMOKE_SYSFS` (default `/sys`),
   `SMOKE_MODULES_BUILTIN` (default `/run/booted-system/kernel/lib/modules/$(uname -r)/modules.builtin`),
   `SMOKE_DOCKER_IMAGE` (required; run with `docker run --rm --network none`),
   `SMOKE_FIRMWARE_ALLOWLIST` (default versioned `scripts/firmware-allowlist.txt`, one
   extended regex per line). Output one line per check in fixed order: `kernel-release`,
   `firmware`, `modules`, `cpufreq`, `docker`; each `PASS <check>` or `FAIL <check>: <detail>`.
   Runs all checks; exit 0 only if all passed.

Shared stubs (`tests/stubs/`, each logs argv to `$STUB_LOG`): `guix` (`hash FILE` prints a
valid nix-base32 from the file's sha256, real passthrough with `GUIX_STUB_REAL_HASH=1`;
`build` exits `$GUIX_STUB_BUILD_EXIT`; `shell ... -- cmd` runs cmd; `pull`/`system` logged),
`git` (logs only), `make` (logs, copies `LSMOD=` file to the log dir, writes `defconfig` on
`savedefconfig`, exits `$MAKE_STUB_EXIT`).

## Cases

### Checker and list (S1)
- T1 all options match → exit 0, no stderr (unit, must) — kernel-package "Complete configuration"
- T2 one `=y` option absent → exit 1, names option and expected value (unit, must) — "Required option missing"
- T3 `# CONFIG_X is not set` where `=y` required → fails naming it (unit, must)
- T4 `=m` where `=y` required → fails (unit, must)
- T5 several mismatches all reported (unit, should)
- T6 `CONFIG_LSM="landlock,yama"` exact; `"yama,landlock"` fails (unit, must) — kernel-config "Comprobación del .config"
- T7 `CONFIG_DRM_I915=n` passes when absent/not set, fails when `=m`/`=y` (unit, must) — "Foreign drivers excluded"
- T8 comments/blank lines ignored (unit, should)
- T9 malformed line → exit 2 naming the line (unit, must)
- T10 missing `.config`, missing or empty list → exit 2 (unit, should)
- T11 `CONFIG_KVM=y` required, only `CONFIG_KVM_AMD=y` present → fails (no prefix match) (unit, must)
- T12 real `required-options.txt` parses and contains at least — enabled: DM_CRYPT, EXT4_FS,
  BLK_DEV_NVME, DRM_AMDGPU, IWLWIFI, R8169, USB_RTL8152, THINKPAD_ACPI, X86_ACPI_CPUFREQ=y,
  KVM_AMD, OVERLAY_FS, BRIDGE_NETFILTER, BT, USB_VIDEO_CLASS; equal: HIBERNATION=y,
  LSM="landlock,yama"; `=n`: DEBUG_INFO, DEBUG_INFO_BTF, DRM_I915, DRM_XE, DRM_NOUVEAU,
  IPMI_HANDLER, X86_AMD_PSTATE (unit, must)

### Package and channel (S1)
- T13 `guix show -L channel` version equals origin tarball version (integration, must) — "Visible version"
- T14 `guix repl -L channel`: origin URI is kernel.org `v<major>.x/linux-<ver>.tar.xz`, sha256 set, no patches/snippet/deblob (integration, must) — "Source origin"
- T15 `guix build -L channel -d linux-thinkpad-p14s-gen1-amd` succeeds (integration, must) — "Local use without publishing"
- T16 `.guix-channel` is `(channel (version 0) (directory "channel"))` without dependencies; no `.scm` under `channel/` mentions `(nongnu`/`(nonguix`; `channel/` contains no openspec/scripts/tests/keys/manifest (unit, must) — "Channel without nonguix"
- T17 module loads and `linux-thinkpad-p14s-gen1-amd` is a public `package?` (integration, must)
- T18 temp git clone, `guix time-machine` with current guix + file:// channel `--disable-authentication -- build -d ...` succeeds (integration, should, minutes)
- T19 `guix system build -L channel -d tests/fixtures/system-config.scm` (minimal OS: LUKS mapped device, ext4 root, this kernel) evaluates (integration, should) — "Buildable initrd" (evaluation part)
- T20 copy of channel with `CONFIG_R8169` removed from defconfig: `guix build` fails before compiling, log names it (integration slow, must) — phase wiring
- T21 real source + defconfig as `p14s_defconfig`, `make p14s_defconfig`: DEBUG_INFO/BTF not y, LSM landlock,yama, HIBERNATION=y, i915/xe/nouveau/IPMI/AMD_PSTATE not set, ACPI_CPUFREQ=y, checker exit 0 (integration slow, must)
- T22 T21 twice in clean trees → identical `.config`; `guix build -d` twice → same `.drv`, no host-path inputs (integration slow, should) — "Reproducible build"

### Channel authentication (S1)
- T23 read commit+fingerprint from README `make-channel-introduction` snippet; `guix git authenticate` succeeds; skips until the signed first commit exists (integration, must) — "Signed commit"
- T24 temp clone + unsigned commit → authenticate fails (integration, must) — "Unauthorized commit"
- T25 temp clone + commit signed by unauthorized throwaway key → fails (integration, should)

### update-linux.sh (S2)
Fixtures built at test time: tiny `linux-<v>/` tree whose fake Makefile implements
`olddefconfig` (adds `CONFIG_NEW_SYMBOL_FOO=y`) and `savedefconfig`; `.tar` signed with a
temp key, then `.tar.xz`; releases.json variants; file:// mirror; fixture `linux.scm` per A.
- T26 already up to date → exit 0, "already up to date", tree unchanged, no download, no build (must)
- T27 7.3.6→7.3.7 `--no-build`: version+hash replaced, other files unchanged (must)
- T28 7.3.9→7.3.10 is newer (numeric compare) (must)
- T29 7.3.6→7.4 (`v7.x`): version, hash, defconfig updated; stdout lists `CONFIG_NEW_SYMBOL_FOO=y` (must)
- T30 7.x→8.0 uses `v8.x` (should)
- T31 upstream older than package → exit 1, no changes (should)
- T32 signature over `.tar` accepted, hash written; verifying the `.xz` must fail this test (must)
- T33 tarball tampered after signing → non-zero, unchanged (must)
- T34 no `.sign` → non-zero, unchanged (must)
- T35 valid signature by key only in ambient GNUPGHOME → non-zero, unchanged (must)
- T36 tarball missing → non-zero, unchanged (should)
- T37 curl stub exits 28 on releases.json → non-zero, unchanged (must) — "kernel.org does not respond"
- T38 every curl call has `--max-time` (must)
- T39 invalid JSON / missing latest_stable / value not matching `^[0-9]+\.[0-9]+(\.[0-9]+)?$` → non-zero, nothing downloaded, unchanged (must)
- T40 `guix hash` fails after verification → unchanged, no temp leftovers in repo (must)
- T41 series jump with failing `make olddefconfig` → neither .scm nor defconfig changed (must)
- T42 temp download dir removed after success and failure (should)
- T43 without `--no-build`: `build -L <repo>/channel linux-thinkpad-p14s-gen1-amd` called; result and elapsed time reported (must) — "Normal run"
- T44 build fails → exit non-zero, failure reported, updated files kept (should) — "Build fails after updating"
- T45 `--no-build` → no build call, files updated, exit 0 (must) — "No build"
- T46 no `git commit/push`, no `guix pull/system` in any run (must)
- T47 unknown option → usage, exit 2, unchanged (should)
- T48 with real `guix hash`, written hash equals it and is valid nix-base32 (integration, should)

### regenerate-defconfig.sh (S3)
- T49 make stub: LSMOD file has keep-only `exfat`, a modprobed-only module, not a module in neither list; order base copy → localmodconfig → trim merge → olddefconfig → savedefconfig (unit, must)
- T50 keep-list comments/blank ignored; `hid-generic`/`hid_generic` collapse (unit, should)
- T51 modprobed file missing/empty → non-zero, defconfig unchanged (unit, must)
- T52 make fails → defconfig unchanged; success → repo defconfig equals output, no leftovers (unit, must)
- T53 real source + real localmodconfig + Guix base: `CONFIG_EXFAT_FS=m`, JFS_FS and NILFS2_FS not set, and trim.config applied (DRM_I915 not set, LSM landlock,yama) (integration slow, must) — both regeneration scenarios
- T54 keep-modules.list contains r8152, cdc_ether, uas, usb_storage, exfat, vfat, ntfs3, isofs, udf, overlay, veth, br_netfilter, bridge, kvm_amd, vfio_pci, uvcvideo, dm_crypt (unit, should)

### smoke-check.sh (S4)
- T55 all healthy → five PASS lines in order, exit 0 (must) — "Correct kernel"
- T56 `uname -r` = `7.3.5-gnu` → first line `FAIL kernel-release` containing it, exit non-zero, remaining checks still reported (must) — "Wrong kernel"
- T57 `7.3.6-p14s-gen1-amd-x` fails (exact suffix) (should)
- T58 dmesg has `Direct firmware load for amdgpu/renoir_dmcub.bin failed with error -2` → `FAIL firmware` naming file (must) — "Firmware not loaded"
- T59 harmless firmware lines → PASS (must)
- T60 iwlwifi newer-API failure matching allowlist → PASS; a non-allowlisted failure alongside it → FAIL (should) — "Tolerated firmware fallback"
- T61 each of amdgpu, iwlwifi, r8169, btusb, thinkpad_acpi, uvcvideo missing in turn → `FAIL modules` naming it; module only in modules.builtin → PASS (must)
- T62 lsmod has `btusb_foo` not `btusb` → fails (should)
- T63 scaling_driver `acpi-cpufreq` → PASS; `amd-pstate`, missing file or other driver → `FAIL cpufreq` (must)
- T64 docker fails → `FAIL docker`; success → stub log shows `run --rm --network none <image>`, no pull; `SMOKE_DOCKER_IMAGE` unset → FAIL docker with reason (must)
- T65 `sudo dmesg` denied → `FAIL firmware` with reason, never PASS on empty log (must) — "Kernel log unreadable"
- T66 after a failed first check the rest run and report (should)

### Cross-slice (SJ, after merge)
- T67 `update-linux.sh --no-build` on temp copy of the real repo with fixtures → module loads and `guix show -L <copy>/channel` shows the new version (integration, must)
- T68 real regenerate-defconfig on real source with real keep list + trim → real checker exits 0 against real required-options.txt (integration slow, must)
- T69 shellcheck passes on scripts, checker and stubs (unit, should)
- T70 version and hash each appear exactly once in linux.scm (unit, should)
- T71 no non-ASCII in scripts/ and checker (unit, should)

## Manual / user checks
- M1 after `guix pull` from GitHub, `guix system build` of real config with the kernel finishes (user, 6.4)
- M2 `guix pull` authenticates with README introduction, no warning (user)
- M3 optional: pull to unsigned commit fails, `guix describe` unchanged
- M4 `guix build -S` output: `.tar` verifies with `gpgv` against `keys/` and `.tar.sign`; sha256 matches `sha256sums.asc` (3.3)
- M5 "Tampered hash": guaranteed by Guix fixed-output derivations — not tested
- M6 `lib/modules/<ver>-p14s-gen1-amd` in build output; on hardware smoke `kernel-release` PASS
- M7 full build finishes with no manual step (3.4)
- M8 `guix system build -L channel <copy of config.scm>` finishes with no module-not-found (6.3)
- M9 `scripts/smoke-check.sh` exits 0 on hardware (user)
- M10 dock: r8152 interface up, ping works; ASM1153 bound to `uas`, write/read-back matches (user)
- M11 s2idle suspend/resume ×3 with display, Wi-Fi, Ethernet working; hibernation N/A until `resume=` (user)
- M12 `docs/results/comparison.md` has both kernels with environment, method, runs, median, p95
- M13 median build time ≤ 3 h else reported as a miss (4.3)
- M14 previous GRUB generation boots 7.2.12; `guix system roll-back` returns to nonguix kernel (6.5)
- M15 `keys/` fingerprints match kernel.org's published list out of band; real update run reaches latest_stable and reports build time (5.1/5.3)

## Out of scope
Compiling the kernel in automated tests and `guix build --check`; M5; network; a real
series jump on real sources (logic in T29/T41, real one at the next jump); performance
numbers (user protocol); doc content beyond the README snippet T23 reads (reviewer checks it).

## Slices
| Slice | Cases | Owns |
|---|---|---|
| S0 | infra | `manifest.scm` (+ `manifest-kernel.scm` if split), `tests/helpers/common.bash`, `tests/stubs/{guix,git,make,lib.bash}` |
| S1 | T1–T25 | `.guix-channel`, `channel/thinkpad-p14s-gen1-amd/packages/linux.scm`, `channel/.../aux-files/{p14s-gen1-amd.defconfig,required-options.txt,check-required-options.sh}`, `tests/unit/{check-required-options,required-options-content,channel-static}.bats`, `tests/integration/{package-eval,channel-auth,kernel-config-source}.bats`, `tests/fixtures/system-config.scm`, `tests/fixtures/required-options/*` |
| S2 | T26–T48 | `scripts/update-linux.sh`, `keys/kernel-org.gpg`, `tests/unit/update-linux.bats`, `tests/integration/update-linux-hash.bats`, `tests/fixtures/update-linux/*` |
| S3 | T49–T54 | `scripts/regenerate-defconfig.sh`, `keep-modules.list`, `trim.config`, `tests/unit/regenerate-defconfig.bats`, `tests/integration/regenerate-defconfig-source.bats`, `tests/fixtures/regenerate/*` |
| S4 | T55–T66 | `scripts/smoke-check.sh`, `scripts/firmware-allowlist.txt`, `tests/unit/smoke-check.bats`, `tests/stubs/smoke/{uname,sudo,lsmod,docker}`, `tests/fixtures/smoke/*` |
| SJ | T67–T71 | `tests/integration/{update-real-module,regenerate-required}.bats`, `tests/unit/lint.bats` |

S1–S4 depend only on S0. Never run S1 and S3 slow tests at once (CPU + unpacked source).
Docs (doc-writer, no slice): `README.md` (introduction snippet in exact
`make-channel-introduction` form), `CLAUDE.md`, `docs/{measurement,modprobed-db,manual-checks,install}.md`, `docs/results/*`.
`.guix-authorizations`, keyring branch and commits: orchestrator.

---

# Part 2 — VM verification and pipeline (tasks group 7)

Planned by test-planner; open questions settled by the user (design D13):
own initrd module list in the package, signature stored in the repo, `slow`
stage sources the tarball from `guix build -S`, s2idle woken by RTC wakealarm.

## New level `vm`
`tests/vm/*.bats`, tags `vm` + `level-a`|`level-b`. Run:
`VM_KERNEL_OUT=<kernel store output> guix shell -m manifest.scm -- bats -r tests/vm --filter-tags vm`.
Needs a built kernel and rw `/dev/kvm`; never builds the kernel. Missing
prerequisite → skip with message, or fail when `VM_TESTS_REQUIRED=1` (set by
verify.sh). Not picked up by the integration runs (separate directory).

## Facts
- `virtualized-operating-system` (gnu/system/vm.scm) adds `cirrus-qemu` to
  `initrd-modules` for kernels ≥ 6.14. linux-libre's `base-initrd-modules`
  property lists ~25 modules; a missing one fails with "kernel module not found".
  The starting defconfig still has them; `localmodconfig` regeneration would drop them.
- Guix busybox cannot join `manifest.scm` (applet symlinks clash). Guest-script
  unit tests run under `sh`, are linted with `shellcheck -s sh`, and also run
  under busybox ash when `BUSYBOX=<path>` is set. Add `cpio` to `manifest.scm`.
- kernel.org `X.Y` → release `X.Y.0-p14s-gen1-amd`.

## Interfaces (continuing A–E)
F. `scripts/lib/kernel-release.sh` (sourced): `kernel_release <linux.scm>` prints
   `<X.Y.Z>-p14s-gen1-amd` (X.Y → X.Y.0); exit 1, no output, unless exactly one
   well-formed `%linux-version` define.

G. `scripts/vm/guest-checks.sh` (POSIX sh). `/init` (from `scripts/vm/init.in`)
   mounts proc/sys/dev/securityfs, runs it, `poweroff -f`. All paths prefixed by
   `${VMTEST_ROOT:-}`; tools via PATH. Cmdline: `vmtest.boot=1|2`,
   `vmtest.release=<expected>`, `vmtest.check_timeout=<s>`. Checks in order:
   kernel-release, luks-ext4-nvme, lsm-no-btf, containers (overlay, namespaces,
   veth, bridge, br_netfilter, nftables), nested-kvm, removable-fs (exfat, vfat,
   ntfs3, isofs loop), usb-storage (one bound to `uas`, one to `usb-storage`),
   usb-net (`cdc_ether`), s2idle-resume (`mem_sleep`=s2idle, RTC wakealarm via
   `rtcwake -m freeze` or equivalent sysfs writes), hibernate-resume.
   Serial lines exactly: `VMTEST PASS <check>`, `VMTEST FAIL <check>: <one-line detail>`,
   `VMTEST HIBERNATE`, `VMTEST DONE`. Boot 1: checks 1–9, `HIBERNATE`, write
   `disk` to `/sys/power/state`; returning success = resumed → PASS hibernate-resume,
   DONE; error → FAIL, DONE. Boot 2: open LUKS swap, write maj:min to
   `/sys/power/resume`; continuing = nothing resumed → FAIL hibernate-resume
   "no hibernation image was resumed", DONE, no other checks. Per-check timeout;
   failures never stop later checks; details collapsed to one line.

H. `scripts/vm/make-initramfs.sh --kernel-out DIR --out FILE [--exclude-module NAME]...`:
   `/init`, guest script, `<kernel-out>/lib/modules/<ver>/`, guest profile
   (`VM_A_GUEST_PROFILE`, default from `scripts/vm/guest-manifest.scm`) and its
   `guix gc -R` closure. Missing required tool → fail naming it, no output file.
   `_`/`-` equivalent in module names.

I. `scripts/vm/run-level-a.sh [--kernel-out DIR] [--initramfs FILE] [--timeout S]`.
   Env (CLI > env > default): `VM_A_QEMU` (qemu-system-x86_64 on PATH),
   `VM_A_KERNEL_OUT` (default `guix build -L <repo>/channel linux-thinkpad-p14s-gen1-amd`;
   needs `bzImage` and `lib/modules/<ver>`), `VM_A_INITRAMFS` (skip generator),
   `VM_A_TIMEOUT` (900 s per boot), `VM_A_CHECK_TIMEOUT` (120), `VM_A_KVM_DEVICE`
   (/dev/kvm, checked rw first), `VM_A_WORKDIR` (mktemp -d), `VM_A_EXTRA_APPEND`,
   `VM_A_MEMORY`/`VM_A_SMP` (untested). QEMU argv contains
   `-enable-kvm -cpu host -nodefaults -no-reboot -kernel <out>/bzImage -initrd <f> -serial file:<workdir>/serial-boot<N>.log`,
   `-append` with `console=ttyS0 panic=-1 vmtest.boot=<N> vmtest.release=<kernel_release> vmtest.check_timeout=<s>`,
   devices nvme, qemu-xhci, usb-uas, usb-storage, usb-net, an RTC; the string
   `virtio` nowhere. Boot 2 only after HIBERNATE seen and QEMU exited, same
   drives, `vmtest.boot=2`. Output: one line per check in order, `PASS <check>` /
   `FAIL <check>: <detail>`; missing result → `FAIL <check>: no result`. Timeout →
   kill QEMU, `vm-a: timeout after <S>s waiting for VM results (boot <N>)` + last 50
   serial lines on stderr. Early QEMU exit before DONE/HIBERNATE → fail at once
   with exit status and serial tail. Exit 0 all pass; 1 FAIL/timeout/crash; 2 usage
   or precondition. Workdir removed on success, kept and printed on failure.

J. Level B: `scripts/vm/level-b-os.scm` (test OS: this kernel, docker service);
   `scripts/vm/level-b.scm` evaluates to a `system-test` (marionette: `uname -r`
   ends in `-p14s-gen1-amd`, `dockerd` running, `docker load` of a
   `guix pack -f docker` store item then `docker run --rm --network none` exits 0).
   Run: `guix build -L <repo>/channel -f scripts/vm/level-b.scm`.

K. `scripts/verify.sh [--from STAGE] [--to STAGE]`; stages in order:
   `unit integration slow build post-build system-build vm-a vm-b`; executables
   `$VERIFY_STAGES_DIR/<stage>` (default `<repo>/scripts/stages/`). Prints
   `==> <stage>` and `<stage>: pass (<n>s)`. Failure: last stderr line
   `verify: FAILED at stage <stage>`, exit 1; usage errors (unknown stage/option,
   missing value, inverted range) exit 2 listing stage names. Timings TSV
   `$VERIFY_RESULTS_DIR/verify-<YYYYmmddTHHMMSSZ>.tsv` (default `<repo>/docs/results`),
   header `stage\tstatus\tseconds\tstarted_utc`, row appended after each stage.
   Kernel handoff: `build` stage's last stdout line = store path, exported as
   `VERIFY_KERNEL_OUT` to later stages; when starting after `build`, use a preset
   `VERIFY_KERNEL_OUT`, else `guix build --dry-run`; if anything "would be built"
   exit 1 `verify: kernel is not built; run the build stage`, never compiling.
   Stages: unit/integration/slow = CLAUDE.md commands (`slow` sets
   `KERNEL_SOURCE_TARBALL` from `guix build -S -L <repo>/channel linux-thinkpad-p14s-gen1-amd`
   when unset); build = `guix build -L <repo>/channel linux-thinkpad-p14s-gen1-amd`;
   post-build = gpgv of the decompressed `guix build -S` tar against
   `keys/kernel-org.gpg` using `keys/signatures/linux-<ver>.tar.sign` (offline, no
   curl), and `$VERIFY_KERNEL_OUT/lib/modules/$(kernel_release)` exists, each
   reported; system-build = `guix system build -L <repo>/channel tests/fixtures/system-config.scm`;
   vm-a / vm-b = `VM_TESTS_REQUIRED=1 VM_KERNEL_OUT=$VERIFY_KERNEL_OUT bats -r tests/vm --filter-tags vm,level-a|level-b`.

L. Package initrd modules (D13): `linux.scm` sets the package's initrd module
   list (laptop: nvme, dm-crypt, xhci_pci, xhci_hcd, usbhid, hid_generic, plus
   whatever the LUKS path needs; VM: virtio_pci, virtio_blk, virtio_net,
   virtio_console, 9pnet, 9pnet_virtio, 9p, cirrus-qemu) via the property Guix's
   `base-initrd-modules` reads. The list is exported or readable for tests.

M. `update-linux.sh` additionally writes `keys/signatures/linux-<ver>.tar.sign`
   (temp file + mv, with the other files, only after every check passed).

Stub/helper changes (S0'): `tests/stubs/guix` gains `GUIX_STUB_BUILD_OUT`,
`GUIX_STUB_SOURCE_OUT` (for `build -S`), `GUIX_STUB_DRY_RUN_STDERR`,
`gc -R` printing `$GUIX_STUB_GC_REFS` lines; defaults unchanged.
`tests/helpers/common.bash` gains `require_vm`.

## Cases
S0': T72 `7.3.6`→`7.3.6-p14s-gen1-amd`; T73 `7.4`→`7.4.0-…`; T74 bad input → exit 1
no output; T132 `require_vm` skips / fails with `VM_TESTS_REQUIRED=1`.

S8 (config, 7.1): T75 real required-options.txt has VIRTIO_PCI, VIRTIO_BLK,
VIRTIO_NET, VIRTIO_CONSOLE, NET_9P, NET_9P_VIRTIO, 9P_FS, DRM_CIRRUS_QEMU each `=m`;
T76 keep list has virtio_pci, virtio_blk, virtio_net, virtio_console, 9pnet,
9pnet_virtio, 9p, cirrus_qemu (and every module of interface L); T77 (slow) real
defconfig expanded → those exactly `m`, checker exit 0; T78 (slow) real
regenerate with a modprobed list lacking them → still `m`; T79 (integration)
the package's initrd module list (interface L) contains the laptop and VM sets,
and (slow) every listed module is `m`/`y` in the expanded real config;
T137 (integration) `guix system build -d` of an OS without `initrd-modules`
using this kernel evaluates.

S5 (level A): T80 healthy guest → 9 PASS in order, HIBERNATE, PASS hibernate-resume,
DONE; T81 modprobe dm_crypt fails → FAIL luks naming dm_crypt, rest still run;
T82 each check can fail (release mismatch shows both; LSM list with selinux;
`/sys/kernel/btf/vmlinux` present; nft/overlay/unshare/veth failure; no
`/dev/kvm`; ntfs3 mount fails; UAS bound to usb-storage; usb-net bound to
rndis_host); T83 `-p14s-gen1-amd-x` fails, missing `vmtest.release` fails; T84 hung
tool killed after check timeout, next checks run; T85 multi-line tool errors →
every line matches the protocol; T86 boot-1 `disk` write fails → FAIL, DONE;
T87 boot 2 nothing resumed → maj:min written, FAIL "no hibernation image was
resumed", DONE, no other checks; T88 s2idle: `mem_sleep` set to s2idle, RTC
wakealarm armed before writing `freeze`; state write failure → FAIL; T89
`shellcheck -s sh` clean, runs under busybox when `BUSYBOX` set; T90 stub-qemu
argv per I, `VM_A_QEMU` honoured, no `virtio`; T91 runner healthy two-boot flow
→ 10 PASS, exit 0; T92 one FAIL → exit 1 with detail; T93 DONE without usb-net →
`FAIL usb-net: no result`; T94 kernel noise and CRLF tolerated; T95 duplicate or
unknown result → FAIL; T96 silent hang with `VM_A_TIMEOUT=2` → timeout message
naming boot 1, serial tail, QEMU dead, non-zero, within timeout + grace; T97
partial then hang; T98 early exit → fails fast with status and tail; T99 boot 2
hangs → timeout names boot 2; T100 `VM_A_KVM_DEVICE=/nonexistent` → exit 2, QEMU
never started; T101 CLI > env > guix build precedence, missing bzImage exit 2,
`VM_A_INITRAMFS` skips generator; T102 workdir removed on success, kept and
printed on failure; T104 `cpio -t` shows executable init, guest script,
`lib/modules/<ver>/modules.dep`, `dm-crypt.ko*`, profile tools, every gc -R path;
T105 `--exclude-module dm_crypt`; T106 profile without cryptsetup → fail, no file;
T107 kernel-out without lib/modules → fail; T108 (vm) real kernel → 10 PASS;
T109 (vm) initramfs without dm_crypt → FAIL luks naming dm_crypt and the eight checks that do not need dm_crypt PASS (hibernate-resume uses an encrypted swap, so it is not asserted); T110 (vm)
`rdinit=/nonexistent` → fails fast with "Kernel panic" in tail.

S6 (level B): T111 (integration) `guix build -L channel -d -f scripts/vm/level-b.scm`
→ one .drv, nothing built; T112 (integration) repl on level-b-os.scm: kernel
name, docker service, image is a store item; T113 (vm) real level B passes.

S7 (pipeline + signature storage): T114 all stub stages pass in order, exit 0;
T115 failing unit / post-build / vm-b → later stages not run, `verify: FAILED at
stage X`, exit 1; T116 `--from build`, `--to slow`, `--from post-build --to
system-build`, `--from X --to X`; T117 usage errors exit 2 listing names; T118
TSV name/header/rows, fail row, unrun stages absent, durations ≥1 for a 1 s stub;
T119 default results dir under repo copy; T120 build stage's last line reaches
later stages as `VERIFY_KERNEL_OUT`; T121 `--from post-build` with "would be
built" → exit 1, no real build; T122 dry-run clean resolves path, preset
`VERIFY_KERNEL_OUT` → no guix call; T123 stage output visible; T124 post-build
healthy fixture (test-key-signed tar in xz via stub `-S`, stored signature,
modules dir) → exit 0; T125 tampered tar or ambient-only key → FAIL naming the
signature; T126 missing/`7.3.6`/`7.3.6-gnu` modules dir → FAIL naming expected path;
T127 version `7.4` expects `7.4.0-p14s-gen1-amd`; T128 both checks reported; T129
post-build makes no curl call; T130 stage argv wiring; T131 slow stage without
`KERNEL_SOURCE_TARBALL` calls `guix build -S -L <repo>/channel linux-thinkpad-p14s-gen1-amd`
and exports its output; T135 update-linux stores `keys/signatures/linux-<new>.tar.sign`
equal to the verified signature on success (patch release and series jump);
T136 every failing update case leaves `keys/signatures/` unchanged.

SJ2: T133 run-level-a.sh on the real linux.scm with stub QEMU → argv has
`vmtest.release=<real version>-p14s-gen1-amd`; T134 lint: shellcheck on verify.sh,
`scripts/stages/*`, `scripts/vm/*.sh`, `scripts/lib/*` (guest files as sh), ASCII
only, no bare grep.

## Out of scope (part 2)
Hardware-only checks (D7); QEMU device fidelity (first real T108 shows it);
a negative real level B run; marionette logic outside a VM; the `/init` wrapper
except via T108–T110; initramfs determinism; verify.sh signals and concurrency;
performance numbers; the 7.5 end-to-end run (a task, not a test); whether the
guix-daemon sandbox sees `/dev/kvm` for level B (check at first T113 run).

## Slices (part 2)
Order: S0' → (S5, S6, S7, S8 in parallel) → SJ2. S8 and the S7 signature-storage
part edit merged S1/S2/S3 files; each slice still owns only its listed files.

| Slice | Cases | Owns |
|---|---|---|
| S0' | T72–T74, T132 | `manifest.scm` (+cpio), `tests/stubs/guix`, `tests/helpers/common.bash`, `scripts/lib/kernel-release.sh`, `tests/unit/{kernel-release,helpers-vm}.bats` |
| S5 | T80–T110 | `scripts/vm/{run-level-a.sh,make-initramfs.sh,guest-checks.sh,init.in,guest-manifest.scm}`, `tests/stubs/vm/**`, `tests/stubs/guest/**`, `tests/fixtures/vm-a/**`, `tests/unit/{vm-a-guest,vm-a-runner,vm-a-initramfs}.bats`, `tests/vm/level-a.bats` |
| S6 | T111–T113 | `scripts/vm/{level-b.scm,level-b-os.scm}`, `tests/integration/vm-b-eval.bats`, `tests/vm/level-b.bats` |
| S7 | T114–T131, T135–T136 | `scripts/verify.sh`, `scripts/stages/*`, `tests/unit/{verify,verify-stages,update-linux-signature}.bats`, `tests/fixtures/verify/**`, `scripts/update-linux.sh` (signature storage only), `keys/signatures/` |
| S8 | T75–T79, T137 | `channel/.../aux-files/required-options.txt`, `.../p14s-gen1-amd.defconfig`, `channel/.../linux.scm` (initrd list only), `keep-modules.list`, `tests/unit/vm-drivers-config.bats`, `tests/integration/{vm-drivers-source,initrd-modules}.bats`, `tests/fixtures/vm-drivers/**` |
| SJ2 | T133, T134 | `tests/unit/{vm-a-real-repo,lint-vm}.bats` |

Run at most one `vm` or slow suite at a time (shared lock).


## Part 2 amendment — s2idle in a third boot (2026-11-25)

First real run: with the module index fixed, checks 1–8 pass; the guest enters
s2idle and the RTC alarm never wakes it, so boot 1 times out and hibernation is
never reached. User decision: move s2idle to its own boot.

Interface changes (supersede G and I where they conflict):
- Boot 1 runs kernel-release … usb-net (8 checks), then the hibernation flow
  (`VMTEST HIBERNATE`, write `disk`). Boot 2 unchanged (resume or FAIL
  hibernate-resume, DONE).
- Boot 3 (`vmtest.boot=3`) runs only s2idle-resume: `mem_sleep`=s2idle, arm the
  RTC alarm (`rtcwake -m no`), print `VMTEST SUSPEND`, write `freeze`; after it
  returns print `VMTEST PASS s2idle-resume` (or FAIL with the write error), DONE.
  New serial line `VMTEST SUSPEND` joins the protocol regex.
- Runner: QEMU gets `-monitor pipe:<workdir>/monitor` (fifos monitor.in/out) in
  every boot. Boot 3 starts after boot 2 regardless of the hibernation result.
  On `VMTEST SUSPEND` it waits `VM_A_WAKE_DELAY` (default 10 s); if no result,
  sends `system_wakeup`; after another delay, `system_powerdown`; it reports the
  wake source that preceded the result on stderr. Boot 3 timeout or crash fails
  only s2idle-resume. Final output order unchanged (10 lines, fixed check order).

New/changed cases: T88b guest boot 3 (only s2idle, SUSPEND before freeze, RTC
armed, PASS after the write returns, write failure FAIL); T88c boot 1 no longer
runs s2idle and prints HIBERNATE after usb-net; T103 (reinstated) runner sends
system_wakeup then system_powerdown after SUSPEND with no result, and none when
the result arrives first; T91b healthy three-boot flow → 10 PASS, exit 0;
T99b boot 3 hang fails only s2idle-resume, the other 9 keep their results;
T90b monitor fifo argv present in all boots. Existing tests asserting the old
two-boot s2idle placement (T80, T88, T91, T96/T97/T99 where they count boots)
need updating by their author; the permission system blocks edits to existing
test files, so the author delivers those changes as a patch for the user.

## Part 2 amendment 2: result port on ttyS1, USB disks settled before hibernation

Found by the first real three-boot run (2026-11-25):
1. Kernel printk on ttyS0 split a protocol line (`VMTEST PASS usb-[ 3.07] sd ...`
   / `storage`), so usb-storage was reported "no result" although it passed.
2. Boot 1 hibernation hung after "Freezing remaining freezable tasks" while the
   usb-storage disk was still being probed (default `delay_use=1`, "deferred
   probe pending"). With `usb-storage.delay_use=0` a diagnostic run gave 10/10.
Observed, not fixed: in boot 3 neither the RTC alarm nor `system_wakeup` wakes
the s2idle guest; `system_powerdown` (ACPI power button) does, and the guest
then reports PASS s2idle-resume.

Decisions: guest protocol lines go to ttyS1 (`results-bootN.log`); ttyS0
(`serial-bootN.log`) keeps the kernel console. The runner parses only the
results file and, on a timeout or early exit, prints both the console tail and
the boot's results file. The runner always adds `usb-storage.delay_use=0`
before `VM_A_EXTRA_APPEND`. Before HIBERNATE, boot 1 waits (bounded by
`vmtest.check_timeout`) for a block device under the uas-bound and the
usb-storage-bound interface; on timeout it prints `FAIL hibernate-resume`
naming the missing driver(s), does not hibernate, and prints DONE.

| ID | Case | Level | Prio |
|---|---|---|---|
| T140 | Every boot gets `-serial file:serial-bootN.log` then `-serial file:results-bootN.log`; `-append` has `console=ttyS0` and no ttyS1 | unit | must |
| T141 | `-append` of all boots contains `usb-storage.delay_use=0`, also with `VM_A_EXTRA_APPEND` | unit | must |
| T142 | `VM_A_EXTRA_APPEND` words come after `usb-storage.delay_use=0` | unit | should |
| T143 | Regression: split line on the console, clean results file: 10 PASS, exit 0 | unit | must |
| T144 | Clean PASS lines only on the console, empty results file: boot 1 fails as early exit, no boot 2, checks "no result" | unit | must |
| T145 | SUSPEND only on the console: no monitor command | unit | should |
| T146 | A kept workdir contains `results-boot1.log`; timeout/exit diagnostics print the results file under its own heading | unit | should |
| T147 | `/init` runs guest-checks with stdout to `/dev/ttyS1`, stderr on the console | unit (static) | must |
| T148 | Defconfig has `SERIAL_8250=y` and `SERIAL_8250_RUNTIME_UARTS` >= 2 | unit (static) | should |
| T149 | usb-storage disk missing, `check_timeout=2`: eight checks, one FAIL hibernate-resume naming usb-storage, DONE, no HIBERNATE, state not written, bounded time | unit | must |
| T150 | uas disk missing: detail names uas only | unit | must |
| T151 | Both missing: detail names both | unit | should |
| T152 | A disk not under a usb-storage-bound interface does not count | unit | should |
| T153 | usb-storage disk appears after ~1 s: HIBERNATE, PASS, DONE | unit | should |
| T154 | Boots 2 and 3 do not wait for USB disks | unit | should |
| T155 | T149 under busybox ash | unit | should |
| T156 | Real VM: "the real kernel passes all ten level A checks" passes | VM | must |
| T157 | Real VM: every non-empty line of `results-boot{1,2,3}.log` starts with `VMTEST `; `serial-boot1.log` has kernel lines | VM | should |

Existing files that change (applied by the user as a patch): both QEMU stubs
(results go to the second `-serial`, new `QSTUB_CONSOLE_<N>` to the first),
`vm-a-runner.bats` and `vm-a-three-boot-runner.bats` (`norm()`, console
fixtures for noise/panic/crash), `vm-a-guest.bats` and
`vm-a-three-boot-guest.bats` (`make_root` creates the USB disks).
Untested: whether `delay_use=0` changes kernel behaviour (only T156 shows it),
a missing ttyS1 inside the guest (T148 + T156), waking s2idle by RTC.

## Amendment 3: optional Docker smoke check, regulatory.db (task 6.7, 2026-12-05)

Spec "Post-boot smoke checks" (updated in f2f23df) and D11: the Docker check
runs only when `SMOKE_DOCKER_IMAGE` names a local image. Unset or empty, the
script prints `SKIP docker: <reason>` as the fifth line, starts no container,
and the skip does not change the exit code. `SKIP` is a third line kind next to
`PASS` and `FAIL`; only the docker check can produce it. This supersedes the
"`SMOKE_DOCKER_IMAGE` (required)" wording in interface E and the "unset → FAIL
docker" part of T64.

Assumptions: the skip line has the form `SKIP docker: <reason>` (same shape as
`FAIL`); `SMOKE_DOCKER_IMAGE=""` is treated as unset.

| ID | Case | Level | Prio |
|---|---|---|---|
| T158 | Healthy, `SMOKE_DOCKER_IMAGE` unset: four PASS lines then `SKIP docker: <non-empty reason>`, exactly five stdout lines, exit 0 ("Correct kernel", "Docker check not requested") | unit | must |
| T159 | Unset, docker stub armed to fail and, in a second run, to hang: no `docker` call in the stub log, SKIP line, exit 0, bounded time (replaces "unset SMOKE_DOCKER_IMAGE fails the docker check…") | unit | must |
| T160 | Unset plus a wrong `uname -r` (and, in a second run, a firmware failure): exit non-zero, the failing line is FAIL, line 5 is SKIP | unit | must |
| T161 | `SMOKE_DOCKER_IMAGE=""`: SKIP, no container, exit 0 | unit | should |
| T162 | The SKIP reason names `SMOKE_DOCKER_IMAGE` | unit | should |
| T163 | Unchanged with the image set: five-PASS healthy run (T55), offline `--rm --network none --pull=never` and no pull (T64), docker failure and docker timeout fail the check and the exit code, T66 | unit | must |
| T164 | The versioned default allowlist does not tolerate a `regulatory.db` load failure: `FAIL firmware` naming it | unit | should |

Manual: M16, on the laptop with `wireless-regdb` in `(firmware ...)`:
`scripts/smoke-check.sh` without `SMOKE_DOCKER_IMAGE` prints `PASS firmware` and
`SKIP docker: …` and exits 0 (task 6.7).

Changed existing tests: the test "unset SMOKE_DOCKER_IMAGE fails the docker
check with a reason and starts no container" is removed (contradicts the spec);
"healthy system reports five PASS lines" stays, with the image set by `setup()`.
`expect_report_shape` stays strict (PASS/FAIL only), since all its callers set
the image.

Untested: the `wireless-regdb` note in `docs/install.md` §4 (no doc-content
tests in this repo; the reviewer checks it, M16 checks the effect); docker
absent from `PATH` (T159's stub log already shows docker is never called);
whitespace-only image names (end up as `FAIL docker`); real containers (VM
levels A and B).

Single slice (S4 files: `scripts/smoke-check.sh`, `tests/unit/smoke-check.bats`),
no external resources.
