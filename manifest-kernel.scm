;; Extras for the slow tests (kernel configuration only, never a compile).
;;   KERNEL_SOURCE_TARBALL=<path> guix shell -m manifest.scm -m manifest-kernel.scm \
;;     -- bats -r tests/integration --filter-tags slow
(specifications->manifest
 '("make" "gcc-toolchain" "flex" "bison" "bc" "perl" "elfutils" "openssl"
   "pkg-config"))
