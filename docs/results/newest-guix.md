# Running the newest Guix on a hosted runner

2026-12-25, `ubuntu-24.04`, throwaway branch, runs 51866308040 and 51866608044.
Pinned Guix: b79e740 (2026-11-27). Newest: f511dbe.

| Step | Time |
|---|---|
| Install the pinned Guix | 76 s |
| Ask for the newest commit | 3 s |
| Complete the cached history with Git | 6 s |
| Get the newest Guix (`guix time-machine`) | 122 s |
| Compute the kernel's store path with it | 1 s |

Disk: 65 GB used of 145 GB afterwards.

`guix time-machine` alone failed in both runs: once with "missing delta bases" and
once with HTTP 504. The image's checkout of Guix is a partial clone, which Guix's own
Git library cannot complete. After `git fetch --no-filter` of the commit into that
checkout it worked.

Both revisions give the same store path for kernel 7.3.11, although their
derivations differ, so that day a laptop with the newest Guix could download the
published kernel.

## A build with the newest Guix

2026-12-26, run 51871694751 on a throwaway branch: this workflow, started by a push,
with a comment added to the defconfig so that the site did not have the kernel.

| Step | Time |
|---|---|
| `check` job, which found the kernel missing | 3 min 33 s |
| Build and `post-build` checks | 41 min |
| Emulated level A boot, 10 of 10 checks | 2 min 44 s |
| `build` job in total | 45 min 32 s |

The exported description names the newest Guix's commit (f511dbe). `confirm` and
`publish` only run on `master` and were skipped.
