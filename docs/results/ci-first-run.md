# First complete CI run

Run 51665517182 (`ci.yml`, pull request #1, head 3f256a4), 2026-12-24,
`ubuntu-24.04` hosted runners. It is the first run of the pull request in which
all four checks passed; earlier runs failed (see "Why an image" in
`docs/ci.md`).

Guix came from `ci/image.lock`, digest `sha256:4216d27fd1ef...`.

| Job | Result | Install Guix (s) | Stage (s) | Whole job (s) |
|---|---|---|---|---|
| `authenticate` | pass | 74 | under 1 | 79 |
| `unit` | pass, 475 tests, 3 skipped (`BUSYBOX` not set) | 81 | 225 | 312 |
| `integration` | pass, 25 tests | 57 | 180 | 248 |
| `slow` | pass, 11 tests | 82 | 221 | 307 |

`unit`, `integration` and `slow` start after `authenticate`; from the first job's
start to the last job's end the run took 394 s.

Stage times come from the `verify.sh` TSV, the others from the job and step
timestamps. The artifacts `verify-unit`, `verify-integration` and `verify-slow`
were present, each with one TSV whose status is `pass`.

This is one run, so it says nothing about the variation between runs.
