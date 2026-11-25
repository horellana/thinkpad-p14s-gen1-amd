#!/usr/bin/env bash
# Generate the level A guest initramfs (cpio newc, gzip): /init, the guest
# checks, the kernel modules and the guest profile with its closure.
#   make-initramfs.sh --kernel-out DIR --out FILE [--exclude-module NAME]...
# Environment: VM_A_GUEST_PROFILE  guest profile (default: built from
#                                  scripts/vm/guest-manifest.scm)
# --exclude-module leaves a module out of the archive ("-" and "_" are the same
# character). On any error no output file is left behind.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Tools the guest checks need from the profile.
REQUIRED_TOOLS=(sh poweroff modprobe cryptsetup mkfs.ext4 mkfs.exfat mkfs.vfat
  mkfs.ntfs mkisofs mount umount unshare ip nft rtcwake mkswap swapon truncate)

die() {
  echo "make-initramfs: $*" >&2
  exit 1
}

usage() {
  echo "usage: make-initramfs.sh --kernel-out DIR --out FILE [--exclude-module NAME]..." >&2
  exit 2
}

kernel_out=''
out=''
excludes=()
while (($# > 0)); do
  case "$1" in
    --kernel-out) (($# >= 2)) || usage; kernel_out=$2; shift 2 ;;
    --out) (($# >= 2)) || usage; out=$2; shift 2 ;;
    --exclude-module) (($# >= 2)) || usage; excludes+=("${2//-/_}"); shift 2 ;;
    *) usage ;;
  esac
done
[[ -n "$kernel_out" && -n "$out" ]] || usage

work=$(mktemp -d)
tmp_out="$out.tmp.$$"
cleanup() {
  chmod -R u+w "$work" 2>/dev/null || true
  rm -rf "$work"
  rm -f "$tmp_out"
}
trap cleanup EXIT

# Kernel modules.
[[ -d "$kernel_out/lib/modules" ]] || die "$kernel_out has no lib/modules directory"
versions=()
for d in "$kernel_out"/lib/modules/*/; do
  [[ -d "$d" ]] && versions+=("$(basename "$d")")
done
((${#versions[@]})) || die "$kernel_out/lib/modules has no kernel release directory"

# Guest profile.
profile=${VM_A_GUEST_PROFILE:-}
if [[ -z "$profile" ]]; then
  guix package -m "$HERE/guest-manifest.scm" -p "$work/guest-profile" >&2 ||
    die "cannot build the guest profile"
  profile="$work/guest-profile"
fi
[[ -d "$profile" ]] || die "guest profile $profile is not a directory"
profile=$(readlink -f "$profile")
for tool in "${REQUIRED_TOOLS[@]}"; do
  [[ -x "$profile/bin/$tool" || -x "$profile/sbin/$tool" ]] ||
    die "guest profile lacks the required tool $tool"
done
mapfile -t closure < <(guix gc -R "$profile")
((${#closure[@]})) || die "guix gc -R $profile listed nothing"

stage="$work/root"
mkdir -p "$stage"/{proc,sys,dev,tmp,run,mnt,bin,sbin,vmtest,lib/modules}
ln -s "$profile/bin/sh" "$stage/bin/sh"
ln -s "$profile/bin/modprobe" "$stage/sbin/modprobe"
sed "s#@PROFILE@#$profile#g" "$HERE/init.in" >"$stage/init"
chmod 755 "$stage/init"
cp "$HERE/guest-checks.sh" "$stage/vmtest/guest-checks.sh"
chmod 755 "$stage/vmtest/guest-checks.sh"

for ver in "${versions[@]}"; do
  cp -a "$kernel_out/lib/modules/$ver" "$stage/lib/modules/$ver"
  chmod -R u+w "$stage/lib/modules/$ver"
  rm -f "$stage/lib/modules/$ver/build" "$stage/lib/modules/$ver/source"
  if ((${#excludes[@]})); then
    while IFS= read -r -d '' f; do
      name=${f##*/}
      name=${name%%.ko*}
      name=${name//-/_}
      for ex in "${excludes[@]}"; do
        [[ "$name" == "$ex" ]] && rm -f "$f"
      done
    done < <(find "$stage/lib/modules/$ver" -type f -name '*.ko*' -print0)
  fi
  # The kernel output has no module database; build it on the staged copy only.
  depmod -b "$stage" "$ver" >&2 || die "depmod failed for $ver"
done

# Closure and profile under their own absolute paths.
while IFS= read -r p; do
  [[ -n "$p" ]] || continue
  [[ -e "$p" || -L "$p" ]] || die "closure path $p does not exist"
  mkdir -p "$stage/${p%/*}"
  cp -a "$p" "$stage/${p%/*}/"
done < <(printf '%s\n' "$profile" "${closure[@]}" | sort -u)

(cd "$stage" && find . -mindepth 1 | cpio -o -H newc -R 0:0 --quiet) | gzip -9 >"$tmp_out"
mv "$tmp_out" "$out"
