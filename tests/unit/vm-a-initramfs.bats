#!/usr/bin/env bats
# scripts/vm/make-initramfs.sh (T104-T107) against a fake kernel output tree,
# a fake guest profile and the guix stub's "gc -R" output.
#
# Resolutions: the archive is cpio (newc), optionally gzip or xz compressed;
# entries are compared after removing a leading "./" or "/"; every "guix gc -R"
# path appears under its own absolute path (without the leading "/"), the
# profile among them; the guest script appears with basename guest-checks.sh;
# required profile tools are a subset of the ones the fake profile provides
# (cryptsetup is required).

bats_require_minimum_version 1.5.0

VER=7.3.6-p14s-gen1-amd
TOOLS=(busybox sh modprobe insmod depmod cryptsetup mkfs.ext4 mkfs.exfat
  mkfs.vfat mkfs.ntfs mkisofs mount umount unshare ip nft rtcwake mkswap
  swapon swapoff losetup dd sleep kill cat sed grep mkdir ls uname poweroff
  dmsetup blkid truncate readlink stat rm head tail tr wc seq date id)

setup() {
  load ../helpers/common
  common_setup
  use_stubs
  KOUT="$TEST_ROOT/kernel-out"
  mkdir -p "$KOUT/lib/modules/$VER/kernel/drivers/md" "$KOUT/lib/modules/$VER/kernel/net/bridge"
  : >"$KOUT/lib/modules/$VER/modules.dep"
  : >"$KOUT/lib/modules/$VER/kernel/drivers/md/dm-crypt.ko"
  : >"$KOUT/lib/modules/$VER/kernel/net/bridge/bridge.ko"
  STORE="$TEST_ROOT/store"
  PROFILE="$TEST_ROOT/profile"
  mkdir -p "$STORE/aaa-busybox/bin" "$STORE/bbb-cryptsetup/sbin" "$PROFILE/bin" "$TEST_ROOT/out"
  local t
  for t in "${TOOLS[@]}"; do
    [[ "$t" == cryptsetup ]] && continue
    printf '#!/bin/sh\n' >"$STORE/aaa-busybox/bin/$t"
    chmod +x "$STORE/aaa-busybox/bin/$t"
    ln -s "$STORE/aaa-busybox/bin/$t" "$PROFILE/bin/$t"
  done
  printf '#!/bin/sh\n' >"$STORE/bbb-cryptsetup/sbin/cryptsetup"
  chmod +x "$STORE/bbb-cryptsetup/sbin/cryptsetup"
  ln -s "$STORE/bbb-cryptsetup/sbin/cryptsetup" "$PROFILE/bin/cryptsetup"
  printf '%s\n' "$STORE/aaa-busybox" "$STORE/bbb-cryptsetup" "$PROFILE" >"$TEST_ROOT/refs"
  export GUIX_STUB_GC_REFS="$TEST_ROOT/refs" VM_A_GUEST_PROFILE="$PROFILE"
  OUTF="$TEST_ROOT/out/initramfs.img"
}

teardown() {
  common_teardown
}

# list_archive [-v]: entries of $OUTF, decompressed if needed.
list_archive() {
  if gzip -t "$OUTF" 2>/dev/null; then
    gzip -dc "$OUTF" | cpio -t "$@" 2>/dev/null
  elif xz -t "$OUTF" 2>/dev/null; then
    xz -dc "$OUTF" | cpio -t "$@" 2>/dev/null
  else
    cpio -t "$@" <"$OUTF" 2>/dev/null
  fi
}

entries() { list_archive | sed 's#^\./##; s#^/##'; }

run_make() {
  run --separate-stderr "$REPO_ROOT/scripts/vm/make-initramfs.sh" --kernel-out "$KOUT" --out "$OUTF" "$@"
}

# T104
@test "the initramfs holds an executable init, the guest script, the kernel modules, the profile tools and every gc -R path" {
  run_make
  echo "stderr: $stderr"
  [[ "$status" -eq 0 ]]
  [[ -f "$OUTF" ]]
  list_archive -v | sed 's#\./##' | command grep -E '^-[r-][w-]x[r-][w-]x[r-][w-]x.* init$'
  entries | command grep -qE '(^|/)guest-checks\.sh$'
  entries | command grep -qx "lib/modules/$VER/modules.dep"
  entries | command grep -qE "^lib/modules/$VER/.*dm-crypt\.ko"
  entries | command grep -qE "^lib/modules/$VER/.*bridge\.ko"
  entries | command grep -qx "${PROFILE#/}/bin/cryptsetup"
  entries | command grep -qx "${STORE#/}/aaa-busybox/bin/busybox"
  local p
  while IFS= read -r p; do
    entries | command grep -qx "${p#/}" || { echo "missing $p"; false; }
  done <"$TEST_ROOT/refs"
}

# T105
@test "--exclude-module dm_crypt leaves dm-crypt out of the archive and keeps the other modules" {
  run_make --exclude-module dm_crypt
  [[ "$status" -eq 0 ]]
  ! entries | command grep -q 'dm-crypt\.ko'
  entries | command grep -qE "^lib/modules/$VER/.*bridge\.ko"
  entries | command grep -qx "lib/modules/$VER/modules.dep"
}

@test "--exclude-module treats dash and underscore as the same character" {
  run_make --exclude-module dm-crypt
  [[ "$status" -eq 0 ]]
  ! entries | command grep -q 'dm-crypt\.ko'
  entries | command grep -qE "^lib/modules/$VER/.*bridge\.ko"
}

# T106
@test "a guest profile without cryptsetup fails naming it and leaves no output file" {
  rm "${PROFILE:?}/bin/cryptsetup"
  run_make
  [[ "$status" -ne 0 ]]
  [[ "$stderr$output" == *cryptsetup* ]]
  [[ ! -e "$OUTF" ]]
}

# T107
@test "a kernel output without lib/modules fails naming it and leaves no output file" {
  rm -r "${KOUT:?}/lib"
  run_make
  [[ "$status" -ne 0 ]]
  [[ "$stderr$output" == *lib/modules* ]]
  [[ ! -e "$OUTF" ]]
}
