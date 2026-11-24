#!/usr/bin/env bats
# The real stage executables in scripts/stages/, run from a repo copy with
# stubbed guix, bats and curl (tests/stubs, tests/fixtures/verify/bin) and a
# throwaway signing key. The post-build stage is exercised on a fixture
# kernel output; the other stages are checked for their argv and environment.

bats_require_minimum_version 1.5.0

setup_file() {
  load ../helpers/common
  load ../fixtures/verify/lib
  vf_make_keys
}

teardown_file() {
  load ../helpers/common
  load ../fixtures/verify/lib
  vf_kill_agents
}

setup() {
  load ../helpers/common
  load ../fixtures/verify/lib
  common_setup
  vf_setup_stages_env
  unset VERIFY_KERNEL_OUT KERNEL_SOURCE_TARBALL
}

teardown() {
  common_teardown
}

# healthy fixture for VERSION; the kernel output carries RELEASE
healthy() { # VERSION RELEASE
  vf_make_repo "$1"
  vf_make_source "$1"
  vf_make_kernel_out "$2"
}

@test "T124 post-build passes on a signed source tarball and a kernel with the expected modules dir" {
  healthy 7.3.6 7.3.6-p14s-gen1-amd
  vf_stage post-build
  [[ "$status" -eq 0 ]]
  [[ "$VF_ALL" != *FAIL* ]]
  # the source came from `guix build -S` of the channel package
  command grep -qE "^guix build -S -L $VF_REPO/channel linux-thinkpad-p14s-gen1-amd\$" "$STUB_LOG"
}

@test "T125 post-build fails naming the signature when the tarball was modified after signing" {
  healthy 7.3.6 7.3.6-p14s-gen1-amd
  vf_tamper_source 7.3.6
  vf_stage post-build
  [[ "$status" -ne 0 ]]
  command grep -qi 'FAIL.*signature' <<<"$VF_ALL"
}

@test "T125 post-build does not trust a valid signature from a key only in the ambient keyring" {
  vf_make_repo 7.3.6
  vf_make_source 7.3.6 "$BATS_FILE_TMPDIR/vfB"
  vf_make_kernel_out 7.3.6-p14s-gen1-amd
  GNUPGHOME="$BATS_FILE_TMPDIR/vfB" gpg --batch --export |
    gpg --batch --quiet --no-default-keyring --keyring trustedkeys.kbx --import 2>/dev/null
  # sanity: the ambient keyring does verify this signature
  gpgv "$VF_REPO/keys/signatures/linux-7.3.6.tar.sign" "$VF_SRC/linux-7.3.6.tar" 2>/dev/null
  vf_stage post-build
  [[ "$status" -ne 0 ]]
  command grep -qi 'FAIL.*signature' <<<"$VF_ALL"
}

@test "T125 post-build fails naming the signature when the stored signature file is missing" {
  healthy 7.3.6 7.3.6-p14s-gen1-amd
  rm "$VF_REPO/keys/signatures/linux-7.3.6.tar.sign"
  vf_stage post-build
  [[ "$status" -ne 0 ]]
  command grep -qi 'FAIL.*signature' <<<"$VF_ALL"
}

@test "T126 post-build fails naming the expected path when lib/modules has no matching directory" {
  healthy 7.3.6 7.3.6-p14s-gen1-amd
  rmdir "$VF_KOUT/lib/modules/7.3.6-p14s-gen1-amd"
  vf_stage post-build
  [[ "$status" -ne 0 ]]
  command grep -q 'FAIL' <<<"$VF_ALL"
  [[ "$VF_ALL" == *"lib/modules/7.3.6-p14s-gen1-amd"* ]]
}

@test "T126 post-build rejects a modules directory named only after the bare version" {
  healthy 7.3.6 7.3.6
  vf_stage post-build
  [[ "$status" -ne 0 ]]
  [[ "$VF_ALL" == *"lib/modules/7.3.6-p14s-gen1-amd"* ]]
}

@test "T126 post-build rejects a modules directory with the -gnu suffix" {
  healthy 7.3.6 7.3.6-gnu
  vf_stage post-build
  [[ "$status" -ne 0 ]]
  [[ "$VF_ALL" == *"lib/modules/7.3.6-p14s-gen1-amd"* ]]
}

@test "T127 post-build expects X.Y.0 in the release for a package version X.Y" {
  healthy 7.4 7.4.0-p14s-gen1-amd
  vf_stage post-build
  [[ "$status" -eq 0 ]]
}

@test "T127 post-build for package version 7.4 names 7.4.0-p14s-gen1-amd when only 7.4-p14s-gen1-amd exists" {
  healthy 7.4 7.4-p14s-gen1-amd
  vf_stage post-build
  [[ "$status" -ne 0 ]]
  [[ "$VF_ALL" == *"lib/modules/7.4.0-p14s-gen1-amd"* ]]
}

@test "T128 post-build reports both a bad signature and a missing modules directory" {
  healthy 7.3.6 7.3.5-p14s-gen1-amd
  vf_tamper_source 7.3.6
  vf_stage post-build
  [[ "$status" -ne 0 ]]
  command grep -qi 'FAIL.*signature' <<<"$VF_ALL"
  command grep 'FAIL' <<<"$VF_ALL" | command grep -q 'lib/modules/7.3.6-p14s-gen1-amd'
}

@test "T129 post-build makes no curl call" {
  healthy 7.3.6 7.3.6-p14s-gen1-amd
  vf_stage post-build
  [[ "$status" -eq 0 ]]
  ! command grep -q '^curl' "$STUB_LOG"
}

@test "T129 post-build makes no curl call when its checks fail either" {
  healthy 7.3.6 7.3.5-p14s-gen1-amd
  vf_tamper_source 7.3.6
  vf_stage post-build
  [[ "$status" -ne 0 ]]
  command grep -qi 'FAIL.*signature' <<<"$VF_ALL"
  ! command grep -q '^curl' "$STUB_LOG"
}

@test "T130 the unit stage runs bats on tests/unit" {
  vf_make_repo 7.3.6
  vf_stage unit
  [[ "$status" -eq 0 ]]
  command grep -qE '^bats .*-r tests/unit' "$STUB_LOG"
}

@test "T130 the integration stage runs bats on tests/integration excluding slow tests" {
  vf_make_repo 7.3.6
  vf_stage integration
  [[ "$status" -eq 0 ]]
  command grep -qE '^bats .*-r tests/integration .*--filter-tags !slow' "$STUB_LOG"
}

@test "T130 the slow stage runs the slow integration tests with the preset source tarball" {
  vf_make_repo 7.3.6
  export KERNEL_SOURCE_TARBALL=/preset/linux-7.3.6.tar.xz
  vf_stage slow
  [[ "$status" -eq 0 ]]
  command grep -qE '^bats .*-r tests/integration .*--filter-tags slow' "$STUB_LOG"
  command grep -qx 'bats-env KERNEL_SOURCE_TARBALL=/preset/linux-7.3.6.tar.xz VM_TESTS_REQUIRED=UNSET VM_KERNEL_OUT=UNSET' "$STUB_LOG"
  ! command grep -q '^guix build -S' "$STUB_LOG"
}

@test "T130 the build stage builds the channel package and prints the store path last" {
  vf_make_repo 7.3.6
  export GUIX_STUB_BUILD_OUT=/gnu/store/11111111111111111111111111111111-linux-p14s
  vf_stage build
  [[ "$status" -eq 0 ]]
  command grep -qE "^guix build -L $VF_REPO/channel linux-thinkpad-p14s-gen1-amd\$" "$STUB_LOG"
  [[ "${lines[-1]}" == /gnu/store/11111111111111111111111111111111-linux-p14s ]]
}

@test "T130 the system-build stage builds the test system config with the channel" {
  vf_make_repo 7.3.6
  vf_stage system-build
  [[ "$status" -eq 0 ]]
  command grep -qE "^guix system build -L $VF_REPO/channel .*tests/fixtures/system-config\.scm\$" "$STUB_LOG"
}

@test "T130 the vm-a stage runs the level-a VM tests against the kernel output, requiring them" {
  vf_make_repo 7.3.6
  export VERIFY_KERNEL_OUT=/gnu/store/22222222222222222222222222222222-linux-p14s
  vf_stage vm-a
  [[ "$status" -eq 0 ]]
  command grep -qE '^bats .*-r tests/vm .*--filter-tags vm,level-a' "$STUB_LOG"
  command grep -qx 'bats-env KERNEL_SOURCE_TARBALL=UNSET VM_TESTS_REQUIRED=1 VM_KERNEL_OUT=/gnu/store/22222222222222222222222222222222-linux-p14s' "$STUB_LOG"
}

@test "T130 the vm-b stage runs the level-b VM tests against the kernel output, requiring them" {
  vf_make_repo 7.3.6
  export VERIFY_KERNEL_OUT=/gnu/store/33333333333333333333333333333333-linux-p14s
  vf_stage vm-b
  [[ "$status" -eq 0 ]]
  command grep -qE '^bats .*-r tests/vm .*--filter-tags vm,level-b' "$STUB_LOG"
  command grep -qx 'bats-env KERNEL_SOURCE_TARBALL=UNSET VM_TESTS_REQUIRED=1 VM_KERNEL_OUT=/gnu/store/33333333333333333333333333333333-linux-p14s' "$STUB_LOG"
}

@test "T130 a stage fails when the command it runs fails" {
  vf_make_repo 7.3.6
  export BATS_STUB_EXIT=1
  vf_stage unit
  [[ "$status" -ne 0 ]]
  command grep -q '^bats ' "$STUB_LOG"
}

@test "T131 the slow stage without KERNEL_SOURCE_TARBALL gets the source from guix build -S and exports it" {
  vf_make_repo 7.3.6
  export GUIX_STUB_SOURCE_OUT=/gnu/store/44444444444444444444444444444444-linux-7.3.6.tar.xz
  vf_stage slow
  [[ "$status" -eq 0 ]]
  command grep -qx "guix build -S -L $VF_REPO/channel linux-thinkpad-p14s-gen1-amd" "$STUB_LOG"
  command grep -qx 'bats-env KERNEL_SOURCE_TARBALL=/gnu/store/44444444444444444444444444444444-linux-7.3.6.tar.xz VM_TESTS_REQUIRED=UNSET VM_KERNEL_OUT=UNSET' "$STUB_LOG"
  command grep -qE '^bats .*--filter-tags slow' "$STUB_LOG"
}
