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
