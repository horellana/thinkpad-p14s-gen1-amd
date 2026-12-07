;; Tooling for the test suite (bats, shellcheck and the tools the scripts use).
;;   guix shell --pure -m manifest.scm -- bats -r tests/unit
;;   guix shell -m manifest.scm -- bats -r tests/integration --filter-tags '!slow'
(specifications->manifest
 '("bats" "bash" "coreutils" "findutils" "grep" "sed" "gawk" "diffutils"
   "tar" "xz" "gzip" "jq" "curl" "gnupg" "git" "shellcheck" "cpio" "kmod"
   ;; tests/vm boots the kernel under QEMU/KVM; do not rely on a system-wide qemu
   "qemu"
   ;; workflow checks (tests/unit/workflows.bats): YAML reader and linter
   "actionlint" "yq"))
