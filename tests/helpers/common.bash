# shellcheck shell=bash
# Shared helpers for the bats suites. Load with:
#   load ../helpers/common      (from tests/unit or tests/integration)
# then call common_setup in setup() and common_teardown in teardown().

export LC_ALL=C

# Repository root, resolved from this file (tests/helpers/common.bash).
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export REPO_ROOT

# common_setup: private HOME, GNUPGHOME, XDG_CACHE_HOME and TMPDIR for one test.
common_setup() {
  TEST_ROOT="${BATS_TEST_TMPDIR:-$(mktemp -d)}"
  export TEST_ROOT
  export HOME="$TEST_ROOT/home"
  export GNUPGHOME="$TEST_ROOT/gnupg"
  export XDG_CACHE_HOME="$TEST_ROOT/cache"
  export TMPDIR="$TEST_ROOT/tmp"
  mkdir -p "$HOME" "$XDG_CACHE_HOME" "$TMPDIR"
  mkdir -p "$GNUPGHOME" && chmod 700 "$GNUPGHOME"
}

# common_teardown: stop any gpg-agent started against the test's GNUPGHOME.
common_teardown() {
  if [[ -n "${GNUPGHOME:-}" && -d "$GNUPGHOME" ]] && command -v gpgconf >/dev/null 2>&1; then
    gpgconf --kill all >/dev/null 2>&1 || true
  fi
}

# copy_repo_tree DEST [PATH...]: copy a minimal repo tree (default: the files
# the scripts and the channel need, those that exist) into DEST, keeping layout.
copy_repo_tree() {
  local dest=$1 path
  shift
  local paths=("$@")
  if ((${#paths[@]} == 0)); then
    paths=(.guix-channel channel scripts keys keep-modules.list trim.config
      builtin-options.list)
  fi
  mkdir -p "$dest"
  for path in "${paths[@]}"; do
    if [[ -e "$REPO_ROOT/$path" ]]; then
      (cd "$REPO_ROOT" && cp -a --parents "$path" "$dest/")
    fi
  done
}

# tree_checksum DIR: one sha256 over relative paths, file modes and contents
# of everything under DIR. Equal output before and after means "unchanged".
tree_checksum() {
  local dir=$1
  (
    cd "$dir" || exit 1
    find . -mindepth 1 -printf '%p %y %m\n' | sort
    find . -type f -print0 | sort -z | xargs -0 -r sha256sum
    find . -type l -print0 | sort -z | xargs -0 -r -n1 readlink
  ) | sha256sum | cut -d' ' -f1
}

# use_stubs: put tests/stubs first on PATH and point STUB_LOG at a fresh log.
use_stubs() {
  export PATH="$REPO_ROOT/tests/stubs:$PATH"
  export STUB_LOG="${TEST_ROOT:?common_setup first}/stub.log"
  : >"$STUB_LOG"
}

# make_test_key HOMEDIR UID: generate a throwaway ed25519 signing key (no
# passphrase) in a fresh GnuPG home at HOMEDIR. Cheap enough for setup_file.
make_test_key() {
  local home=$1 uid=$2
  mkdir -p "$home" && chmod 700 "$home"
  GNUPGHOME="$home" gpg --batch --quiet --pinentry-mode loopback --passphrase '' \
    --quick-generate-key "$uid" ed25519 sign never >/dev/null 2>&1
}

# export_keyring HOMEDIR OUT: write HOMEDIR's public keys to OUT (binary
# keyring usable by gpgv).
export_keyring() {
  GNUPGHOME="$1" gpg --batch --export >"$2"
}

# sign_detached HOMEDIR FILE SIG: binary detached signature of FILE into SIG.
sign_detached() {
  GNUPGHOME="$1" gpg --batch --quiet --pinentry-mode loopback --passphrase '' \
    --detach-sign --output "$2.sig.tmp" "$2" && mv "$2.sig.tmp" "$3"
}

# require_kernel_source: skip unless KERNEL_SOURCE_TARBALL names a file.
# Slow tests never download the source.
require_kernel_source() {
  if [[ -z "${KERNEL_SOURCE_TARBALL:-}" ]]; then
    skip "KERNEL_SOURCE_TARBALL is not set (path to a local linux-X.Y.tar.xz); slow test skipped"
  fi
  if [[ ! -f "$KERNEL_SOURCE_TARBALL" ]]; then
    skip "KERNEL_SOURCE_TARBALL=$KERNEL_SOURCE_TARBALL is not a file; slow test skipped"
  fi
}

# require_vm: skip unless the VM tests can run: VM_KERNEL_OUT names a directory
# containing bzImage, and the KVM device (VM_A_KVM_DEVICE, default /dev/kvm) is
# readable and writable. With VM_TESTS_REQUIRED=1 a missing prerequisite fails.
require_vm() {
  local kvm=${VM_A_KVM_DEVICE:-/dev/kvm} reason=''
  if [[ -z "${VM_KERNEL_OUT:-}" ]]; then
    reason="VM_KERNEL_OUT is not set (kernel output directory with bzImage)"
  elif [[ ! -f "$VM_KERNEL_OUT/bzImage" ]]; then
    reason="VM_KERNEL_OUT=$VM_KERNEL_OUT has no bzImage"
  elif [[ ! -r "$kvm" || ! -w "$kvm" ]]; then
    reason="$kvm is not readable and writable"
  fi
  [[ -z "$reason" ]] && return 0
  if [[ "${VM_TESTS_REQUIRED:-}" == 1 ]]; then
    echo "require_vm: $reason" >&2
    return 1
  fi
  skip "$reason; VM test skipped"
}
