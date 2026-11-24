# shellcheck shell=bash
# Helpers for tests/unit/verify.bats and tests/unit/verify-stages.bats. Load after
# helpers/common:
#   load ../helpers/common
#   load ../fixtures/verify/lib
VF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/stubs/lib.bash
. "$VF_DIR/../../stubs/lib.bash"

VF_STAGES=(unit integration slow build post-build system-build vm-a vm-b)
VF_PKG_DIR=channel/thinkpad-p14s-gen1-amd/packages

# vf_make_stages: stub stage executables in $VF_STAGES_DIR, ordered log in
# $VERIFY_ORDER_LOG, results in $VERIFY_RESULTS_DIR, all exported.
vf_make_stages() {
  local s
  VF_STAGES_DIR="$TEST_ROOT/stages"
  mkdir -p "$VF_STAGES_DIR" "$TEST_ROOT/results"
  for s in "${VF_STAGES[@]}"; do
    cp "$VF_DIR/stage-stub" "$VF_STAGES_DIR/$s"
    chmod +x "$VF_STAGES_DIR/$s"
  done
  echo /gnu/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-linux-stub-out >"$VF_STAGES_DIR/build.out"
  VERIFY_ORDER_LOG="$TEST_ROOT/order.log"
  : >"$VERIFY_ORDER_LOG"
  export VF_STAGES_DIR VERIFY_ORDER_LOG
  export VERIFY_STAGES_DIR="$VF_STAGES_DIR"
  export VERIFY_RESULTS_DIR="$TEST_ROOT/results"
  unset VERIFY_KERNEL_OUT
}

# vf_ran: stage names that ran, in order, space separated.
vf_ran() { awk '{printf "%s%s", sep, $1; sep=" "} END {print ""}' "$VERIFY_ORDER_LOG"; }

# vf_kernel_out STAGE: VERIFY_KERNEL_OUT seen by STAGE.
vf_kernel_out() {
  sed -n "s/^$1 VERIFY_KERNEL_OUT=//p" "$VERIFY_ORDER_LOG"
}

# vf_run ARGS...: run verify.sh of REPO_ROOT (or $VF_REPO), separate stderr.
vf_run() {
  run --separate-stderr bash "${VF_REPO:-$REPO_ROOT}/scripts/verify.sh" "$@"
}

# vf_tsv: the single timings file of the run.
vf_tsv() {
  local -a f=("${1:-$VERIFY_RESULTS_DIR}"/verify-*.tsv)
  [[ ${#f[@]} -eq 1 && -f "${f[0]}" ]] || return 1
  printf '%s\n' "${f[0]}"
}

# --- post-build fixtures ---------------------------------------------------

# vf_make_keys: trusted key A and ambient-only key B in $BATS_FILE_TMPDIR.
vf_make_keys() {
  make_test_key "$BATS_FILE_TMPDIR/vfA" "Fixture Kernel Signer <a@example.invalid>"
  make_test_key "$BATS_FILE_TMPDIR/vfB" "Fixture Ambient Signer <b@example.invalid>"
  export_keyring "$BATS_FILE_TMPDIR/vfA" "$BATS_FILE_TMPDIR/vfA.gpg"
}

vf_kill_agents() {
  local h
  for h in "$BATS_FILE_TMPDIR/vfA" "$BATS_FILE_TMPDIR/vfB"; do
    GNUPGHOME="$h" gpgconf --kill all >/dev/null 2>&1 || true
  done
}

# vf_setup_stages_env: fixture bin (bats, curl) and shared stubs first on PATH.
vf_setup_stages_env() {
  export STUB_LOG="$TEST_ROOT/stub.log"
  : >"$STUB_LOG"
  export PATH="$VF_DIR/bin:$REPO_ROOT/tests/stubs:$PATH"
}

# vf_make_repo VERSION: repo copy in $VF_REPO with the real scripts, a fixture
# linux.scm, the test keyring as keys/kernel-org.gpg and docs/results.
vf_make_repo() {
  VF_REPO="$TEST_ROOT/repo"
  copy_repo_tree "$VF_REPO" scripts docs/results
  mkdir -p "$VF_REPO/$VF_PKG_DIR" "$VF_REPO/keys/signatures"
  sed -e "s/@VERSION@/$1/" -e "s/@HASH@/0000000000000000000000000000000000000000000000000000/" \
    "$REPO_ROOT/tests/fixtures/update-linux/linux.scm.in" >"$VF_REPO/$VF_PKG_DIR/linux.scm"
  cp "$BATS_FILE_TMPDIR/vfA.gpg" "$VF_REPO/keys/kernel-org.gpg"
  export VF_REPO
}

# vf_make_source VERSION [SIGNER_HOME]: tiny signed source tarball.
#   $VF_SRC/linux-VERSION.tar.xz   what the guix stub returns for `build -S`
#   $VF_REPO/keys/signatures/linux-VERSION.tar.sign  detached signature of the .tar
vf_make_source() {
  local ver=$1 signer=${2:-$BATS_FILE_TMPDIR/vfA} b
  VF_SRC="$TEST_ROOT/src"
  b="$VF_SRC/build"
  mkdir -p "$b/linux-$ver"
  printf 'VERSION = %s\n' "$ver" >"$b/linux-$ver/Makefile"
  (cd "$b" && tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner \
    -cf "$VF_SRC/linux-$ver.tar" "linux-$ver")
  sign_detached "$signer" "$VF_SRC/linux-$ver.tar" "$VF_REPO/keys/signatures/linux-$ver.tar.sign"
  xz -c "$VF_SRC/linux-$ver.tar" >"$VF_SRC/linux-$ver.tar.xz"
  export GUIX_STUB_SOURCE_OUT="$VF_SRC/linux-$ver.tar.xz"
}

# vf_tamper_source VERSION: change the .tar.xz after it was signed.
vf_tamper_source() {
  xz -dc "$VF_SRC/linux-$1.tar.xz" >"$VF_SRC/t.tar"
  printf 'tampered' >>"$VF_SRC/t.tar"
  xz -c "$VF_SRC/t.tar" >"$VF_SRC/linux-$1.tar.xz"
}

# vf_make_kernel_out RELEASE...: fake kernel output with lib/modules/RELEASE.
vf_make_kernel_out() {
  VF_KOUT="$TEST_ROOT/kernel-out"
  mkdir -p "$VF_KOUT/lib/modules"
  local r
  for r in "$@"; do mkdir -p "$VF_KOUT/lib/modules/$r"; done
  export VERIFY_KERNEL_OUT="$VF_KOUT"
}

# vf_stage NAME: run the real stage executable from the repo copy.
vf_stage() {
  local name=$1
  shift
  run --separate-stderr bash -c 'cd "$1" && shift && exec "$@"' _ "$VF_REPO" "$VF_REPO/scripts/stages/$name" "$@"
  VF_ALL="$output"$'\n'"$stderr"
}
