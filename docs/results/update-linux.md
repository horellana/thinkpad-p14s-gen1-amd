# Real run: scripts/update-linux.sh (task 5.3)

## Run 1 — 2026-11-27

- Command: `scripts/update-linux.sh` (default, with build), from the repository
  root at commit b766381, against kernel.org's `releases.json`.
- Output: `current: 7.3.6   latest stable: 7.3.6` / `already up to date.`, exit 0.
- Repository: unchanged (`git status` clean after the run).

The package was already at `latest_stable`, so the script made no change and
did not build; the "build finishes and reports its time" path was not exercised
against kernel.org. That path is covered by the unit tests in
`tests/unit/update-linux.bats` (new patch release, series jump, `--no-build`).
The user accepted this as completing task 5.3; the next real release will run
the build path.
