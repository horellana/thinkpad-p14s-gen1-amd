# First runs of `kernel-build`

Pull request #4, 2026-12-25, `ubuntu-24.04` hosted runners, kernel 7.3.11 (GCC).
`publish` was skipped in both, as it must be on a pull request.

| | Run 51792953473 (fad7d1a) | Run 51797150117 (ac55c55) |
|---|---|---|
| Install Guix | 91 s | 81 s |
| Kernel's `build` phase | 1164 s | 2017 s |
| Kernel's `install` phase | 10.5 s | 18.1 s |
| Whole `build` job | 22 min 14 s | 36 min 43 s |
| Archive | 30,005,800 bytes | the same |

Between the two runs the recipe lost only an unused file, and the kernels are
identical (`kernel-reproducibility.md`). The second run was slower almost
throughout, without a pause, which points to a slower machine. The processor
model was not recorded. The timeout is 90 minutes.

Not checked yet: that a pull request changing only documentation does not start
the workflow.
