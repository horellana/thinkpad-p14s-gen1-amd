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

## A published kernel

Pull request #5, run 51840208589 (63dab6b), 2026-12-25. The same kernel was already
on the substitute site, so the job downloaded it. `confirm` and `publish` were
skipped, as they must be on a pull request.

| Step | Time |
|---|---|
| Install Guix | 83 s |
| Get the published kernel (30 MB) | 2 s |
| `verify.sh --from build --to post-build` | 23 s |
| Whole `build` job | 1 min 57 s |

The exported kernel has the published store path and content hash.

## First runs on `master` with `confirm`

Commit d2c4a55, 2026-12-25, kernel 7.3.11, already published.

| | Run 51844932746 (push) | Run 51845678169 (by hand) |
|---|---|---|
| `build` (downloaded) | 1 min 52 s | 1 min 49 s |
| `confirm` | 1 min 27 s | 1 min 47 s |
| `publish` | failed in the last step | 1 min 58 s |

The first run signed and uploaded the site, but `deploy-pages` asked for the
list of artifacts about half a second after the upload and GitHub did not list
`github-pages` yet. The site stayed as it was. A new run published it, with the
page. The store path and content hash are the same as before. The root
answers 200, lists the kernel of `kernels.json`, and `guix weather` finds it on
the site.

The `ci` run of the same push (51844932776) took 1 min 23 s in `authenticate` and
skipped `unit`, `integration` and `slow`, because the pull request had passed
them.

Not checked yet: that a pull request changing only documentation does not start
the workflow.
