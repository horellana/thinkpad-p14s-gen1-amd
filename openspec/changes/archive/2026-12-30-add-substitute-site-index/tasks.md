# Tasks

## 1. Page

- [x] 1.1 Write the template and the helper (D1); unit tests cover one and three kernels, order, sizes, the commit only on the newest, escaping of `<`, `&` and quotes, and that the page has no script and no external resource
- [x] 1.2 Call it from `make-substitute-site.sh` without the key file's path (D3); unit tests check that a failing helper publishes nothing and that the files Guix reads are byte for byte the same with and without the page
- [x] 1.3 Add the test that the page and `docs/substitutes.md` name the same URL, key file and server order (D2), and mention the page in that document; verify the lint tests pass

## 2. Verify

- [x] 2.1 Open the page made from the real published kernel in a browser, wide and narrow, and show it to the maintainer before publishing
- [x] 2.2 After the next publication, verify that the root answers 200 with the page, that its list matches `kernels.json`, and that `guix build -n` still finds the kernel
