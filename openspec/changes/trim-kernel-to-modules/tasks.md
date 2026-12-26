# Tasks

## 1. Everything as modules

- [x] 1.1 Record the baseline in `docs/results/`: options, image and module sizes, loaded modules, build time, boot time and kernel memory, with the method of each
- [x] 1.2 Add `scripts/modules-by-default.sh` and `builtin-options.list` (D2, D2a) and use them in `regenerate-defconfig.sh` (with `--keep-unused`) and in the new-series path of `update-linux.sh`; unit tests with a stubbed `make` cover the order, the list, a missing reason and a name that does not exist
- [x] 1.3 Add the test that no listed exception is missing and no unlisted option is built in though it can be a module; verify it fails with today's defconfig
- [x] 1.4 Regenerate without removing drivers, update `required-options.txt` and the initrd modules; verify the build and VM levels A and B
- [ ] 1.5 With the maintainer, start it on the laptop; verify the smoke check, the manual checks, and that a USB disk, a container and a virtual machine load their modules by themselves

## 2. Remove what is not used

- [ ] 2.1 After at least a week of normal use of that kernel, make the list of drivers that would be removed, grouped, and review it with the maintainer
- [ ] 2.2 Regenerate with the collected list; verify the build and VM levels A and B

## 3. Options that cannot be modules

- [ ] 3.1 Make the list of candidates per group (D3) and review it with the maintainer
- [ ] 3.2 Cut one group per commit in `trim.config`; verify the build after each one and VM levels A and B at the end

## 4. Keep it small

- [ ] 4.1 Add the limits and their check (D4); unit tests cover below, at and above a limit, and that the added options are named
- [ ] 4.2 With the maintainer, start the final kernel and repeat the checks of 1.5
- [ ] 4.3 Record the comparison with the baseline and update `README.md` and `docs/modprobed-db.md`; verify the lint tests pass
