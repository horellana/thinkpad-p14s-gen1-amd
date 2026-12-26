# Tasks

## 1. Facts to confirm first

- [x] 1.1 On a runner, measure the time and disk space that `guix time-machine` with the newest Guix needs to compute the kernel's path; record them in `docs/results/`

## 2. Site

- [x] 2.1 Compute the expected path with the description's Guix commit (D2); unit tests cover the pinned, the resolved and any other commit, the last one refused before the key is used
- [x] 2.2 Keep both current kernels and raise the maximum (D3); unit tests cover a full site, both paths equal, and a current kernel that is the oldest

## 3. Workflow

- [x] 3.1 Add the workflow (D4 to D6): resolve, compute, stop if published, otherwise build, confirm and publish; tests check the rules, that the commit is resolved once, and that nothing is built when the path is published
- [x] 3.2 Document it in `docs/ci.md` and `docs/substitutes.md`, including the remaining gap; verify the lint tests pass

## 4. Verify

- [ ] 4.1 Verify on GitHub a run that finds the path published and, one that has to build, with a changed recipe in a throwaway branch and without publishing; record both
- [ ] 4.2 After a real change of the recipe in Guix, verify that `guix pull` and `guix build -n` on the laptop announce a download
