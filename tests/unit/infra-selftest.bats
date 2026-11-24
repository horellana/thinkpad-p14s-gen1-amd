#!/usr/bin/env bats
# Sanity checks for the shared helpers and stubs themselves.

setup_file() {
  load ../helpers/common
  export KEY_HOME="$BATS_FILE_TMPDIR/keyhome"
  make_test_key "$KEY_HOME" "selftest <selftest@example.invalid>"
}

setup() {
  load ../helpers/common
  common_setup
  use_stubs
}

teardown() {
  common_teardown
}

@test "common_setup gives each test private HOME, GNUPGHOME, XDG_CACHE_HOME and TMPDIR" {
  for v in HOME GNUPGHOME XDG_CACHE_HOME TMPDIR; do
    [[ "${!v}" == "$TEST_ROOT"/* ]]
    [[ -d "${!v}" ]]
  done
  [[ "$LC_ALL" == C ]]
}

@test "REPO_ROOT points at the repository root" {
  [[ -d "$REPO_ROOT/tests/helpers" ]]
  [[ -f "$REPO_ROOT/manifest.scm" ]]
}

@test "use_stubs puts the stubs first on PATH" {
  [[ "$(command -v guix)" == "$REPO_ROOT/tests/stubs/guix" ]]
  [[ "$(command -v git)" == "$REPO_ROOT/tests/stubs/git" ]]
  [[ "$(command -v make)" == "$REPO_ROOT/tests/stubs/make" ]]
}

@test "tree_checksum is stable when unchanged and differs after any change" {
  mkdir -p "$TEST_ROOT/t/sub"
  echo a >"$TEST_ROOT/t/sub/f"
  before=$(tree_checksum "$TEST_ROOT/t")
  [[ "$before" == "$(tree_checksum "$TEST_ROOT/t")" ]]
  echo b >>"$TEST_ROOT/t/sub/f"
  [[ "$before" != "$(tree_checksum "$TEST_ROOT/t")" ]]
  echo a >"$TEST_ROOT/t/sub/f"
  [[ "$before" == "$(tree_checksum "$TEST_ROOT/t")" ]]
  touch "$TEST_ROOT/t/extra"
  [[ "$before" != "$(tree_checksum "$TEST_ROOT/t")" ]]
}

@test "copy_repo_tree copies only the requested paths" {
  copy_repo_tree "$TEST_ROOT/copy" manifest.scm tests/stubs
  [[ -f "$TEST_ROOT/copy/manifest.scm" ]]
  [[ -x "$TEST_ROOT/copy/tests/stubs/guix" ]]
  [[ ! -e "$TEST_ROOT/copy/openspec" ]]
}

@test "require_kernel_source skips with a clear message when KERNEL_SOURCE_TARBALL is unset" {
  # bats' skip cannot be observed from inside a test, so replace it.
  run bash -c 'unset KERNEL_SOURCE_TARBALL; skip() { echo "SKIP: $*"; }; source "$1"; require_kernel_source' _ "$REPO_ROOT/tests/helpers/common.bash"
  [[ "$output" == *"KERNEL_SOURCE_TARBALL is not set"* ]]
}

@test "make_test_key and export_keyring produce a keyring that verifies a detached signature" {
  echo payload >"$TEST_ROOT/data"
  sign_detached "$KEY_HOME" "$TEST_ROOT/data" "$TEST_ROOT/data.sig"
  export_keyring "$KEY_HOME" "$TEST_ROOT/keyring.gpg"
  run gpgv --keyring "$TEST_ROOT/keyring.gpg" "$TEST_ROOT/data.sig" "$TEST_ROOT/data"
  [[ "$status" -eq 0 ]]
  echo tampered >>"$TEST_ROOT/data"
  run gpgv --keyring "$TEST_ROOT/keyring.gpg" "$TEST_ROOT/data.sig" "$TEST_ROOT/data"
  [[ "$status" -ne 0 ]]
}

@test "guix stub logs argv and hash prints 52 nix-base32 characters" {
  echo hello >"$TEST_ROOT/f"
  run guix hash "$TEST_ROOT/f"
  [[ "$status" -eq 0 ]]
  [[ "$output" =~ ^[0-9a-df-np-sv-z]{52}$ ]]
  [[ "$(cat "$STUB_LOG")" == "guix hash $TEST_ROOT/f" ]]
}

@test "guix stub hash is the sha256 of the file, so different files differ" {
  echo one >"$TEST_ROOT/a"
  echo two >"$TEST_ROOT/b"
  [[ "$(guix hash "$TEST_ROOT/a")" == "$(guix hash "$TEST_ROOT/a")" ]]
  [[ "$(guix hash "$TEST_ROOT/a")" != "$(guix hash "$TEST_ROOT/b")" ]]
}

@test "guix stub build exits with GUIX_STUB_BUILD_EXIT" {
  run guix build -L ch pkg
  [[ "$status" -eq 0 ]]
  GUIX_STUB_BUILD_EXIT=3 run guix build -L ch pkg
  [[ "$status" -eq 3 ]]
  [[ "$(sed -n 2p "$STUB_LOG")" == "guix build -L ch pkg" ]]
}

@test "guix stub shell runs the command after --" {
  run guix shell -m manifest.scm -- echo ran-inside
  [[ "$status" -eq 0 ]]
  [[ "$output" == ran-inside ]]
}

@test "guix stub logs pull and system without doing anything" {
  run guix pull
  [[ "$status" -eq 0 ]]
  run guix system build x.scm
  [[ "$status" -eq 0 ]]
  [[ "$(cat "$STUB_LOG")" == $'guix pull\nguix system build x.scm' ]]
}

@test "git stub only logs argv" {
  run git commit -m "a message"
  [[ "$status" -eq 0 ]]
  [[ -z "$output" ]]
  [[ "$(cat "$STUB_LOG")" == "git commit -m a message" ]]
}

@test "make stub logs argv, copies the LSMOD file and writes defconfig on savedefconfig" {
  echo "exfat 1 0 - Live 0x0" >"$TEST_ROOT/lsmod.txt"
  mkdir "$TEST_ROOT/work"
  cd "$TEST_ROOT/work"
  run make LSMOD="$TEST_ROOT/lsmod.txt" localmodconfig
  [[ "$status" -eq 0 ]]
  [[ ! -e defconfig ]]
  cmp "$TEST_ROOT/lsmod.txt" "$TEST_ROOT/make.lsmod"
  run make savedefconfig
  [[ "$status" -eq 0 ]]
  [[ -s defconfig ]]
  [[ "$(cat "$STUB_LOG")" == "make LSMOD=$TEST_ROOT/lsmod.txt localmodconfig"$'\nmake savedefconfig' ]]
}

@test "make stub exits with MAKE_STUB_EXIT and writes nothing" {
  cd "$TEST_ROOT"
  MAKE_STUB_EXIT=2 run make savedefconfig
  [[ "$status" -eq 2 ]]
  [[ ! -e defconfig ]]
}

@test "guix stub build prints GUIX_STUB_BUILD_OUT and keeps the default otherwise" {
  run guix build -f x.scm
  [[ "$output" == /gnu/store/*-linux-stub ]]
  GUIX_STUB_BUILD_OUT=/gnu/store/custom-out run guix build -f x.scm
  [[ "$output" == /gnu/store/custom-out ]]
}

@test "guix stub build -S prints GUIX_STUB_SOURCE_OUT" {
  export GUIX_STUB_BUILD_OUT=/gnu/store/build-out GUIX_STUB_SOURCE_OUT=/gnu/store/source-out
  run guix build -S linux
  [[ "$output" == /gnu/store/source-out ]]
  run guix build linux
  [[ "$output" == /gnu/store/build-out ]]
}

@test "guix stub build --dry-run and -n print GUIX_STUB_DRY_RUN_STDERR to stderr only" {
  export GUIX_STUB_DRY_RUN_STDERR="would build: foo"
  for flag in --dry-run -n; do
    run --separate-stderr guix build "$flag" linux
    [[ "$stderr" == *"would build: foo"* ]]
    [[ "$output" != *"would build"* ]]
  done
  run --separate-stderr guix build linux
  [[ "$stderr" != *"would build"* ]]
}

@test "guix stub gc -R prints the lines of GUIX_STUB_GC_REFS" {
  printf '%s\n' /gnu/store/aaa-one /gnu/store/bbb-two >"$TEST_ROOT/refs"
  GUIX_STUB_GC_REFS="$TEST_ROOT/refs" run guix gc -R /gnu/store/x
  [[ "$status" -eq 0 ]]
  [[ "$output" == $'/gnu/store/aaa-one\n/gnu/store/bbb-two' ]]
}
