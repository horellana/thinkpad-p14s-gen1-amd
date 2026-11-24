# Results

Measurements taken with the protocol in `../measurement.md`. Two files live here
once the user has run it:

- `baseline.md`: nonguix's kernel (before switching).
- `comparison.md`: both kernels side by side.

Do not write numbers that were not measured. Build time also lands here
(`build-time.md` or a section of `comparison.md`).

## Format of `baseline.md`

```
# Baseline: <kernel version and package>

## Environment
- Date:
- guix describe (paste):
- uname -r:
- BIOS version:
- Power: AC / battery, charge level at start
- Brightness (value and max):
- Other: dock connected or not, Wi-Fi, running services

## Method
(per metric: command, duration, N runs, link to docs/measurement.md section)

## Results
| Metric | Unit | N | Runs (raw) | Median | p95 |
|---|---|---|---|---|---|
| Build time | min | | | | |
| Boot time (kernel) | s | | | | |
| Boot time (to Shepherd ready) | s | | | | |
| Idle battery power | W | | | | |
| Kernel + modules size | MiB | | | | |

## Notes
(anomalies, runs discarded and why)
```

## Format of `comparison.md`

Same Environment and Method sections for each kernel, then:

```
| Metric | Unit | Baseline median | Baseline p95 | Custom median | Custom p95 | N (each) |
|---|---|---|---|---|---|---|

## Verdict
- Build time median <= 3 h: yes/no (a miss is reported as a failure)
- Anything claimed as an improvement must point to a row above.
```

If N is too small for a meaningful p95, say so next to the value.
