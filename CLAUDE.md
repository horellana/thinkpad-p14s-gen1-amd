# CLAUDE.md

Guix channel `thinkpad-p14s-gen1-amd`: package `linux-thinkpad-p14s-gen1-amd`
(vanilla kernel.org kernel trimmed for a ThinkPad P14s Gen 1 AMD). See
`README.md` for the overview and `openspec/` for specs, design and tasks.

## Layout

- `channel/` contains only Guile modules and their aux files. `guix pull`
  compiles every `.scm` under it, so no manifests, tests or scripts there. Every
  file a `local-file` refers to lives under `channel/`.
  - `channel/thinkpad-p14s-gen1-amd/packages/linux.scm`: the package.
  - `channel/thinkpad-p14s-gen1-amd/packages/aux-files/`: defconfig,
    `required-options.txt`, `check-required-options.sh`.
- `scripts/`: `update-linux.sh`, `regenerate-defconfig.sh`, `smoke-check.sh`,
  `firmware-allowlist.txt`.
- `keys/` (kernel.org keyring), `keep-modules.list`, `trim.config`,
  `manifest.scm`, `tests/`, `docs/`, `openspec/`.
- No nonguix imports anywhere in `channel/`.

## Tests

Tools come from `manifest.scm` (bats, shellcheck, ...).

- Unit (no daemon, no network):
  `guix shell --pure -m manifest.scm -- bats -r tests/unit`
- Integration (needs system `guix` and its daemon, no network):
  `guix shell -m manifest.scm -- bats -r tests/integration --filter-tags '!slow'`
- Slow (real kernel source; runs `make *defconfig`/`localmodconfig`, never
  compiles the kernel, never downloads; skips with a message if the variable is
  unset):
  `KERNEL_SOURCE_TARBALL=<path> guix shell -m manifest.scm -m manifest-kernel.scm -- bats -r tests/integration --filter-tags slow`
  `guix build -S -L "$PWD/channel" linux-thinkpad-p14s-gen1-amd` prints a
  usable tarball path.

Any `guix ... -L` must use an absolute path (`-L "$PWD/channel"` from the repo
root): linux.scm's `local-file`s resolve against the load path, so a relative
`-L channel` fails with `canonicalize-path: No such file or directory`.

Do not run the S1 and S3 slow tests at the same time.

## Updating the kernel

Only with `scripts/update-linux.sh` (`--no-build` skips the validation build).
Never edit `%linux-version` or `%linux-hash` in `linux.scm` by hand. The script
does not commit or push.

## Regenerating the defconfig

`scripts/regenerate-defconfig.sh --modules <modprobed-db file> --source <kernel tree> [--base <config>]`.
Input is the modprobed-db list plus `keep-modules.list`; `trim.config` holds the
`=y` cuts. Collection is described in `docs/modprobed-db.md`. Do not hand-edit
the defconfig.

## Conventions

- English only: code, comments, docs, commit messages.
- Commits are GPG-signed (`commit.gpgsign` is set in this repository) with
  conventional prefixes: `feat:`, `fix:`, `chore:`, `docs:`, `test:`.
- `.guix-authorizations` lists the allowed signing key; an unsigned or
  unauthorized commit breaks `guix pull` for the channel.
- Pushing and publishing are the user's call. Do not push.
