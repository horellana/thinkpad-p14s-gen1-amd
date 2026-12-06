# Build time: linux-thinkpad-p14s-gen1-amd

## Run 1 — 7.3.6, starting defconfig (task 3.4)

### Environment
- Date: 2026-11-24, started 23:21:31 UTC
- Machine: ThinkPad P14s Gen 1 AMD, Ryzen 7 PRO 4750U (16 threads), 30 GB RAM, on AC
- Repository commit: 842d410
- Derivation: `/gnu/store/vyqhqy3vq2whak1iajlyvlqs3zgnx8fm-linux-thinkpad-p14s-gen1-amd-7.3.6.drv`
- Output: `/gnu/store/jvf445439bcdfcw864hngj2wpflcjc6n-linux-thinkpad-p14s-gen1-amd-7.3.6`
- Configuration: starting defconfig (Guix 7.3 base plus trims; no `localmodconfig` yet)
- Load: other test suites ran intermittently during the build

### Method
`guix build --cores=16 --max-jobs=1 -L "$PWD/channel" linux-thinkpad-p14s-gen1-amd`,
wall-clock seconds from `date +%s` before and after. Kernel `make` ran with
`-j 16`. Note: this machine's guix-daemon defaults to `--cores=2`; without
`--cores` the build runs `make -j 2` (an earlier run at 2 cores was aborted).

### Results
| Metric | Unit | N | Runs (raw) | Median | p95 |
|---|---|---|---|---|---|
| Build time (starting defconfig, 16 cores) | min | 1 | 47.2 | 47.2 | n/a |
| bzImage size | MiB | 1 | 15 | 15 | n/a |
| lib/modules size | MiB | 1 | 106 | 106 | n/a |
| Modules (`*.ko*`) | count | 1 | 6677 | 6677 | n/a |

### Notes
- Single run (N=1): not a median of the protocol's N=3, and the machine was not
  idle. Within the 3 h limit with a wide margin; task 4.3 measures the trimmed
  configuration.

## Full pipeline run — 2026-11-27 (task 7.5)

`scripts/verify.sh` at commit bcabe47 passed all eight stages
(`verify-20261127T211756Z.tsv`). Its `build` row (3 s) is a store cache hit, not
a build time: HEAD evaluates to the same derivation and output as Run 1 above
(`vyqhqy3v…-linux-thinkpad-p14s-gen1-amd-7.3.6.drv` →
`jvf44543…-linux-thinkpad-p14s-gen1-amd-7.3.6`), so Run 1's 47.2 min is the
build time for this kernel. Likewise `vm-b` (15 s) reused the existing
successful output of the level B test derivation for these exact inputs
(`qrj46s8y…-level-b-test`, 4 expected passes in `level-b.log`), not a fresh
boot. `verify-20261125T*.tsv` are the two earlier runs that stopped at `vm-a`
before the ttyS1 result port and USB settle fix (7e74097).

## Run 2 — 7.3.6, starting defconfig (task 3.4)

### Environment
- Date: 2026-11-27, finished 22:29:44 UTC
- Machine: as Run 1, on AC
- Repository commit: 8bd2707 (same derivation and output as Run 1)
- Load: otherwise idle apart from htop and a few light `sudo dmesg` / `herd status`
  calls; the build tree lives in the `/tmp` tmpfs (about 17 of 24 GiB), RAM was
  26/29 GiB used with 7 GiB of swap in use near the end

### Method
`time guix build --no-substitutes --check --cores=$(nproc) -L "$PWD/channel" linux-thinkpad-p14s-gen1-amd`
(the `docs/measurement.md` command), `make -j 16`.

### Results
| Metric | Unit | N | Runs (raw) | Median | p95 |
|---|---|---|---|---|---|
| Build time (starting defconfig, 16 cores) | min | 2 | 47.2, 49.8 | 48.5 | n/a |

### Notes
- `--check` exited 1: `derivation ... may not be deterministic: output
  /gnu/store/jvf44543…-linux-thinkpad-p14s-gen1-amd-7.3.6 differs`. The build is
  not bit-reproducible; what differs was not investigated.
- Run 2 is a `--check` rebuild of Run 1's output (same commit and derivation),
  not a build of a fresh derivation.
- N=2, below the protocol's N=3; the 3 h limit is checked on the trimmed
  configuration in task 4.3.

## Run 3 — 7.3.6, trimmed defconfig (task 4.3)

### Environment
- Date: 2026-12-06, started 04:51:01 UTC
- Machine: ThinkPad P14s Gen 1 AMD, Ryzen 7 PRO 4750U (16 threads), 30 GB RAM, on AC
- Repository commit: 80700db (defconfig from `localmodconfig` over 216
  modprobed-db modules plus `keep-modules.list`)
- Derivation: `/gnu/store/aj53j7rl6nxr2as6kcmnpmi616pn14pg-linux-thinkpad-p14s-gen1-amd-7.3.6.drv`
- Output: `/gnu/store/rch2nlw2qsq6g9dm0iqr2lx0iwjbhvly-linux-thinkpad-p14s-gen1-amd-7.3.6`
- Load: desktop session in use, no other builds or test suites

### Method
Three consecutive runs of
`guix build --no-substitutes --cores=16 --max-jobs=1 -L "$PWD/channel" linux-thinkpad-p14s-gen1-amd`;
run 1 built the output, runs 2 and 3 added `--check` (full rebuild and
comparison). Wall-clock seconds from `date +%s` before and after each run.

### Results
| Metric | Unit | N | Runs (raw) | Median | p95 |
|---|---|---|---|---|---|
| Build time (trimmed defconfig, 16 cores) | min | 3 | 14.3, 14.7, 14.7 | 14.7 | 14.7 (nearest rank, N=3: the maximum) |
| bzImage size | MiB | 1 | 14.0 | 14.0 | n/a |
| lib/modules size | MiB | 1 | 13.2 | 13.2 | n/a |
| Store item total | MiB | 1 | 37.7 | 37.7 | n/a |
| Modules (`*.ko*`) | count | 1 | 315 | 315 | n/a |

### Notes
- Median 14.7 min, well within the 3 h limit; about 3.3 times faster than the
  starting defconfig (47.2 and 49.8 min, runs 1 and 2, N=1 each, different
  load).
- Both `--check` runs exited 0: unlike run 2 of the starting defconfig, the
  trimmed build was bit-reproducible in these runs.
- Sizes: regular files, symlinks not followed, in MiB.
