#!/usr/bin/env bats
# Build parallelism: guix-daemon defaults to --cores=2 here, and the guix build
# argv is pinned by other tests, so the kernel builds export GUIX_BUILD_OPTIONS
# with --cores=<n> (n = $KERNEL_BUILD_CORES, else nproc), keeping any existing
# GUIX_BUILD_OPTIONS content. Covered: scripts/stages/build, the validation
# build of scripts/update-linux.sh and the fallback build of
# scripts/vm/run-level-a.sh. tests/stubs/env-guix/guix records the variable.

bats_require_minimum_version 1.5.0

FIX="$BATS_TEST_DIRNAME/../fixtures/vm-a/serial"

setup_file() {
  load ../helpers/common
  load ../fixtures/update-linux/lib
  ul_make_keys
}

teardown_file() {
  load ../helpers/common
  load ../fixtures/update-linux/lib
  ul_kill_agents
}

setup() {
  load ../helpers/common
  load ../fixtures/update-linux/lib
  common_setup
  ul_setup
  export PATH="$REPO_ROOT/tests/stubs/env-guix:$PATH"
  export ENVSTUB_LOG="$TEST_ROOT/env.log"
  : >"$ENVSTUB_LOG"
  unset GUIX_BUILD_OPTIONS KERNEL_BUILD_CORES
  NPROC=$(nproc)
}

teardown() {
  common_teardown
}

# assert_cores N: exactly one guix build ran, with exactly one --cores=N word.
assert_cores() {
  local lines words w n=0
  mapfile -t lines <"$ENVSTUB_LOG"
  [[ ${#lines[@]} -ge 1 ]] || { echo "guix build was never called"; return 1; }
  line=${lines[-1]}
  line=${line#GUIX_BUILD_OPTIONS=}
  # shellcheck disable=SC2206
  words=($line)
  for w in "${words[@]}"; do
    case "$w" in
      --cores=*) n=$((n + 1)); [[ "$w" == "--cores=$1" ]] || { echo "got $w, want --cores=$1"; return 1; } ;;
    esac
  done
  [[ "$n" -eq 1 ]] || { echo "want one --cores word in [$line], got $n"; return 1; }
}

# assert_has_word WORD: the last recorded value contains WORD as a word.
assert_has_word() {
  [[ " ${line} " == *" $1 "* ]] || { echo "[$line] lacks $1"; return 1; }
}

run_stage() {
  run --separate-stderr "$REPO_ROOT/scripts/stages/build"
  [[ "$status" -eq 0 ]]
}

run_update() {
  ul_make_repo 7.3.6
  ul_make_release 7.3.7
  ul_write_releases 7.3.7
  ul_run
  [[ "$status" -eq 0 ]]
}

# run_level_a: the runner without VM_A_KERNEL_OUT, so it builds the kernel.
run_level_a() {
  local copy="$TEST_ROOT/repo-a" kout="$TEST_ROOT/kernel-out"
  copy_repo_tree "$copy" scripts
  mkdir -p "$copy/channel/thinkpad-p14s-gen1-amd/packages"
  printf '(define %%linux-version "7.3.6")\n' >"$copy/channel/thinkpad-p14s-gen1-amd/packages/linux.scm"
  mkdir -p "$kout/lib/modules/7.3.6-p14s-gen1-amd"
  : >"$kout/bzImage"
  : >"$kout/lib/modules/7.3.6-p14s-gen1-amd/modules.dep"
  : >"$TEST_ROOT/initramfs.img"
  : >"$TEST_ROOT/kvm"
  mkdir -p "$TEST_ROOT/q"
  export QSTUB_DIR="$TEST_ROOT/q"
  export QSTUB_SERIAL_1="$FIX/boot1-healthy.log" QSTUB_SERIAL_2="$FIX/boot2-healthy.log"
  export VM_A_QEMU="$REPO_ROOT/tests/stubs/vm/qemu-system-x86_64"
  export VM_A_KVM_DEVICE="$TEST_ROOT/kvm"
  export VM_A_INITRAMFS="$TEST_ROOT/initramfs.img"
  export GUIX_STUB_BUILD_OUT="$kout"
  unset VM_A_KERNEL_OUT VM_A_TIMEOUT VM_A_CHECK_TIMEOUT VM_A_WORKDIR VM_A_EXTRA_APPEND
  run --separate-stderr "$copy/scripts/vm/run-level-a.sh"
  [[ "$status" -eq 0 ]] || { echo "stderr: $stderr"; return 1; }
}

# --- scripts/stages/build ----------------------------------------------------

@test "the build stage builds with all cores of the machine by default" {
  run_stage
  assert_cores "$NPROC"
}

@test "the build stage builds with KERNEL_BUILD_CORES cores when it is set" {
  export KERNEL_BUILD_CORES=5
  run_stage
  assert_cores 5
}

@test "the build stage keeps a pre-existing GUIX_BUILD_OPTIONS next to --cores" {
  export GUIX_BUILD_OPTIONS='--keep-failed'
  run_stage
  assert_cores "$NPROC"
  assert_has_word --keep-failed
}

@test "the build stage keeps a pre-existing GUIX_BUILD_OPTIONS when KERNEL_BUILD_CORES is set" {
  export GUIX_BUILD_OPTIONS='--keep-failed' KERNEL_BUILD_CORES=5
  run_stage
  assert_cores 5
  assert_has_word --keep-failed
}

# --- scripts/update-linux.sh validation build --------------------------------

@test "the update-linux validation build uses all cores of the machine by default" {
  run_update
  assert_cores "$NPROC"
}

@test "the update-linux validation build uses KERNEL_BUILD_CORES cores when it is set" {
  export KERNEL_BUILD_CORES=5
  run_update
  assert_cores 5
}

@test "the update-linux validation build keeps a pre-existing GUIX_BUILD_OPTIONS next to --cores" {
  export GUIX_BUILD_OPTIONS='--keep-failed'
  run_update
  assert_cores "$NPROC"
  assert_has_word --keep-failed
}

# --- scripts/vm/run-level-a.sh fallback build --------------------------------

@test "the level A runner builds the kernel with all cores of the machine by default" {
  run_level_a
  assert_cores "$NPROC"
}

@test "the level A runner builds the kernel with KERNEL_BUILD_CORES cores when it is set" {
  export KERNEL_BUILD_CORES=5
  run_level_a
  assert_cores 5
}

@test "the level A runner keeps a pre-existing GUIX_BUILD_OPTIONS next to --cores" {
  export GUIX_BUILD_OPTIONS='--keep-failed'
  run_level_a
  assert_cores "$NPROC"
  assert_has_word --keep-failed
}
