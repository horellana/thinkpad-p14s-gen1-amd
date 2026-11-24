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
- Slow: `KERNEL_SOURCE_TARBALL=<path> guix shell -m manifest.scm -- bats -r tests/integration --filter-tags slow`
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
