#!/usr/bin/env bats
# The /init that make-initramfs.sh installs from scripts/vm/init.in. The
# kernel's CONFIG_MODPROBE_PATH (/run/current-system/profile/bin/modprobe)
# does not exist in the initramfs, so /init must write /sbin/modprobe to
# /proc/sys/kernel/modprobe after mounting /proc and before the guest checks.
#
# Choice: init uses absolute paths (/proc, /dev/console) and cannot run under
# a fake root without privileges, so the test extracts /init from a generated
# initramfs and checks the order of its commands.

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
  mkdir -p "$KOUT/lib/modules/$VER/kernel/drivers/md"
  : >"$KOUT/lib/modules/$VER/modules.order"
  : >"$KOUT/lib/modules/$VER/modules.builtin"
  : >"$KOUT/lib/modules/$VER/modules.dep"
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


# init_lines: the /init of the generated archive, numbered.
init_lines() {
  if gzip -t "$OUTF" 2>/dev/null; then
    gzip -dc "$OUTF"
  elif xz -t "$OUTF" 2>/dev/null; then
    xz -dc "$OUTF"
  else
    cat "$OUTF"
  fi | cpio -i --quiet --to-stdout init 2>/dev/null | command grep -n ''
}

# first_line REGEX: number of the first init line matching REGEX.
first_line() {
  local n
  n=$(init_lines | command grep -E "^[0-9]+:[^#]*$1" | head -n 1 | cut -d: -f1)
  [[ -n "$n" ]] || { echo "no init line matches $1"; return 1; }
  echo "$n"
}

@test "init points kernel.modprobe at /sbin/modprobe after mounting /proc and before the guest checks" {
  run --separate-stderr "$REPO_ROOT/scripts/vm/make-initramfs.sh" --kernel-out "$KOUT" --out "$OUTF"
  echo "stderr: $stderr"
  [[ "$status" -eq 0 ]]
  local mnt set chk
  mnt=$(first_line 'mount .*proc +/proc')
  set=$(first_line '/sbin/modprobe.*>[ ]*/proc/sys/kernel/modprobe')
  chk=$(first_line 'guest-checks\.sh')
  echo "mount=$mnt set=$set checks=$chk"
  ((mnt < set))
  ((set < chk))
}
