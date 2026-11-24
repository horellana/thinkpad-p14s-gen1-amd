# thinkpad-p14s-gen1-amd

A GNU Guix channel that ships `linux-thinkpad-p14s-gen1-amd`: a vanilla
kernel.org kernel, always on the latest stable release, with a configuration
trimmed for a ThinkPad P14s Gen 1 AMD (Renoir). It does not depend on nonguix
or on Guix's configuration for the current series.

- Source: the kernel.org tarball (no deblobbing, no patches).
- Configuration: a versioned defconfig in this repository. The build only reads
  it. A build phase checks `required-options.txt` against the generated
  `.config` and fails within minutes if a required option is missing.
- Trimmed: only the modules this machine uses (collected with modprobed-db plus
  `keep-modules.list`), no Intel/NVIDIA GPUs, no IPMI, no `DEBUG_INFO`,
  `CONFIG_LSM="landlock,yama"`.
- Distributed as an authenticated channel: commits are GPG-signed and
  `.guix-authorizations` names the signing key.

Firmware (`linux-firmware`) and microcode (`microcode-initrd`) still come from
nonguix at the system level, in `/etc/config.scm`. Packaging them here is out of
scope.

## Use

Add the channel to your channels (see `docs/install.md` for the guix-home
form), using this introduction so `guix pull` authenticates it:

```scheme
(channel
  (name 'thinkpad-p14s-gen1-amd)
  (url "https://github.com/<OWNER>/thinkpad-p14s-gen1-amd")
  (branch "master")
  (introduction
   (make-channel-introduction
    "9c49ca2256e0bed8841ff0986bffc6c119c2dd3c"
    (openpgp-fingerprint
     "8D21 3830 A8C5 37BD 9C68  3D31 DDD6 A68B 1976 7006"))))
```

`<OWNER>` is a placeholder: the GitHub repository does not exist yet. Replace it
with the real account before using the snippet.

Then `guix pull`, and in `/etc/config.scm`:

```scheme
(use-modules (thinkpad-p14s-gen1-amd packages linux))
;; ...
(kernel linux-thinkpad-p14s-gen1-amd)
```

Full steps, version pinning and rollback: `docs/install.md`.

To try it from a checkout without publishing:

```sh
guix build -L "$PWD/channel" linux-thinkpad-p14s-gen1-amd
```

Run it from the repository root. `-L` must be an absolute path: the package's
`local-file`s resolve against the load path, and a relative `-L channel` fails
with `canonicalize-path: No such file or directory`.

## Layout

```
.guix-channel            (channel (version 0) (directory "channel")), no dependencies
.guix-authorizations     key allowed to sign commits
channel/                 only Guile modules and their aux files (what guix pull compiles)
  thinkpad-p14s-gen1-amd/packages/linux.scm       package; %linux-version and %linux-hash
  thinkpad-p14s-gen1-amd/packages/aux-files/      defconfig, required-options.txt,
                                                  check-required-options.sh
scripts/                 update-linux.sh, regenerate-defconfig.sh, smoke-check.sh,
                         firmware-allowlist.txt
keys/                    pinned kernel.org signing keys (kernel-org.gpg)
keep-modules.list        modules kept regardless of what modprobed-db saw
trim.config              =y cuts applied when regenerating the defconfig
manifest.scm             tools for tests (manifest-kernel.scm may add the slow-test tools)
tests/                   bats: unit/, integration/, stubs/, fixtures/, helpers/
docs/                    install, measurement, modprobed-db, manual-checks, results/
openspec/                specs, design and tasks of the change
```

## Updating the kernel

Only with `scripts/update-linux.sh`. It reads kernel.org's `latest_stable`,
verifies the PGP signature against `keys/`, rewrites the version and hash, and
builds. Never edit `%linux-version` or `%linux-hash` by hand.

## Regenerating the defconfig

`scripts/regenerate-defconfig.sh --modules <modprobed-db file> --source <kernel tree>`.
See `docs/modprobed-db.md`.

## Verification

- Automated: bats tests, see `CLAUDE.md` for the commands.
- After booting the kernel: `scripts/smoke-check.sh`.
- Manual (dock, suspend, rollback): `docs/manual-checks.md`.
- Performance claims: only through `docs/measurement.md`; results in `docs/results/`.
