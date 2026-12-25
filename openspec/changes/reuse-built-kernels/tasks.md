# Tasks

## 1. Facts to confirm first

- [ ] 1.1 On a runner, check with a small store item that the CI image's daemon uses a substitute from a `file://` directory and from the live site once its key is authorized, and that an unprivileged `guix build --substitute-urls` is honored; record the result in `design.md`

## 2. Download published kernels

- [ ] 2.1 Authorize `keys/substitutes.pub` and add the site's URL in the `build` job (D1); extend `tests/unit/workflows.bats` so that it is the last URL and no other workflow authorizes that key; verify the unit suite and `actionlint` pass
- [ ] 2.2 Report in the run's summary whether the kernel was compiled, downloaded or reused; verify with unit tests on recorded Guix output for the three cases
- [ ] 2.3 Verify on GitHub that a manual run on `master` for the published kernel downloads it, passes `post-build` and publishes it again unchanged; record the time in `docs/results/ci-kernel-build.md`

## 3. Reuse within a pull request

- [ ] 3.1 Write the script that offers a stored kernel to Guix (D2); unit tests cover a match, a damaged archive, a description of another store path and an empty cache, each of the last three ending in "compile"; an integration test restores a small item through it
- [ ] 3.2 Add the cache steps for `pull_request` only, with the action pinned by SHA; extend `workflows.bats` to fail if a cache step can run on `master` or if the key lacks the store path; verify the unit suite passes
- [ ] 3.3 Document in `docs/ci.md` when the kernel is compiled and how to force it; verify the lint tests pass
- [ ] 3.4 Verify on GitHub that a second push to a pull request without a kernel change does not compile, and that a new kernel on `master` does; record both times
