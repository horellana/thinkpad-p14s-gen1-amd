#!/usr/bin/env bash
# Updates linux-thinkpad-p14s-gen1-amd to kernel.org's latest stable release,
# or to the version given with --to: reads latest_stable from releases.json
# (not with --to), downloads the tarball and its signature, verifies the
# signature against a pinned keyring and that the tarball holds that version,
# then rewrites %linux-version and %linux-hash in linux.scm
# and keeps the verified signature as keys/signatures/linux-<version>.tar.sign.  On a series jump (major.minor
# changes) it also regenerates the defconfig with olddefconfig,
# modules-by-default.sh and savedefconfig, and prints the new symbols.  Ends with `guix build` unless --no-build; the
# commit and any reconfigure are left to the user.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
pkg_dir="$repo/channel/thinkpad-p14s-gen1-amd/packages"
scm="$pkg_dir/linux.scm"
defconfig="$pkg_dir/aux-files/p14s-gen1-amd.defconfig"

releases_url=${UPDATE_LINUX_RELEASES_URL:-https://www.kernel.org/releases.json}
mirror=${UPDATE_LINUX_MIRROR:-https://cdn.kernel.org/pub/linux/kernel}
keyring=${UPDATE_LINUX_KEYRING:-$repo/keys/kernel-org.gpg}

usage() {
  cat <<USAGE
Usage: ${0##*/} [--no-build] [--to VERSION] [--save-configs DIR]

Update the kernel package to kernel.org's latest stable release.

  --to VERSION update to VERSION (x.y or x.y.z) without reading releases.json
  --save-configs DIR
               on a series change, write the full configurations before and
               after to DIR/old.config and DIR/new.config (DIR absent or empty)
  --no-build   update linux.scm (and the defconfig) without running guix build
  -h, --help   show this help

Environment: UPDATE_LINUX_RELEASES_URL, UPDATE_LINUX_MIRROR, UPDATE_LINUX_KEYRING
USAGE
}

# shellcheck source=scripts/lib/build-cores.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib/build-cores.sh"

die() {
  echo "error: $*" >&2
  exit 1
}

build=1
to=
save_dir=
usage_error() {
  echo "error: $*" >&2
  usage >&2
  exit 2
}
version_re='^[1-9][0-9]{0,3}\.(0|[1-9][0-9]{0,3})(\.[1-9][0-9]{0,3})?$'
while (($# > 0)); do
  case "$1" in
    --no-build) build=0 ;;
    --to)
      [[ -z "$to" ]] || usage_error "--to given twice"
      [[ "${2-}" =~ $version_re ]] || usage_error "--to needs a version (x.y or x.y.z)"
      to=$2
      shift
      ;;
    --save-configs)
      [[ -n "${2-}" ]] || usage_error "--save-configs needs a directory"
      save_dir=$2
      shift
      ;;
    -h | --help) usage; exit 0 ;;
    *) usage_error "unknown option: $1" ;;
  esac
  shift
done

fetch() { # URL OUTPUT
  curl -fsSL --max-time 300 --connect-timeout 20 -o "$2" "$1"
}

# vcmp A B: prints -1, 0 or 1 comparing dotted numeric versions.
vcmp() {
  local -a a b
  local i x y
  IFS=. read -ra a <<<"$1"
  IFS=. read -ra b <<<"$2"
  for i in 0 1 2; do
    x=$((10#${a[i]:-0}))
    y=$((10#${b[i]:-0}))
    if ((x < y)); then echo -1; return; fi
    if ((x > y)); then echo 1; return; fi
  done
  echo 0
}

current=$(sed -n 's/^(define %linux-version "\([^"]*\)")$/\1/p' "$scm")
[[ -n "$current" ]] || die "cannot read %linux-version from $scm"
if [[ -n "$save_dir" && -e "$save_dir" ]]; then
  [[ -d "$save_dir" && -z "$(ls -A -- "$save_dir")" ]] ||
    die "not an empty directory: $save_dir"
fi

tmp=$(mktemp -d)
cleanup() { rm -rf "$tmp"; }
trap cleanup EXIT

# latest: the version to update to
if [[ -n "$to" ]]; then
  latest=$to
  echo "current: $current   requested: $latest"
else
  fetch "$releases_url" "$tmp/releases.json" || die "cannot fetch $releases_url"
  latest=$(jq -er '.latest_stable.version // empty' "$tmp/releases.json") ||
    die "no latest_stable.version in releases.json"
  [[ "$latest" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] ||
    die "unexpected latest_stable version: $latest"
  echo "current: $current   latest stable: $latest"
fi

case "$(vcmp "$latest" "$current")" in
  0) echo "already up to date."; exit 0 ;;
  -1) die "upstream $latest is older than the package version $current" ;;
esac

# fetch_verified VER: download linux-VER.tar.xz and .tar.sign into $tmp and
# check the signature, which kernel.org makes over the uncompressed tar.  The
# signature does not cover the file name, so also check that the tarball holds
# linux-VER and not another release.
fetch_verified() {
  local ver=$1 base top
  base="$mirror/v${ver%%.*}.x/linux-$ver"
  fetch "$base.tar.xz" "$tmp/linux-$ver.tar.xz" || die "cannot download $base.tar.xz"
  fetch "$base.tar.sign" "$tmp/linux-$ver.tar.sign" || die "cannot download $base.tar.sign"
  xz -dc "$tmp/linux-$ver.tar.xz" >"$tmp/linux-$ver.tar" ||
    die "cannot decompress linux-$ver.tar.xz"
  gpgv --keyring "$keyring" "$tmp/linux-$ver.tar.sign" "$tmp/linux-$ver.tar" 2>/dev/null ||
    die "signature verification failed for linux-$ver.tar"
  top=$(tar -tf "$tmp/linux-$ver.tar" | cut -d/ -f1 | sort -u) ||
    die "cannot list linux-$ver.tar"
  [[ "$top" == "linux-$ver" ]] || die "linux-$ver.tar.xz holds $top, not linux-$ver"
  rm -f "$tmp/linux-$ver.tar"
}

kmake() { # TREE TARGET
  guix shell -m "$repo/manifest-kernel.scm" -- make -C "$1" "$2"
}

fetch_verified "$latest"

hash=$(guix hash "$tmp/linux-$latest.tar.xz") || die "guix hash failed"
[[ "$hash" =~ ^[0-9a-z]+$ ]] || die "unexpected guix hash output: $hash"

new_defconfig=
mm() { local -a p; IFS=. read -ra p <<<"$1"; echo "${p[0]}.${p[1]}"; }
if [[ "$(mm "$latest")" != "$(mm "$current")" ]]; then
  fetch_verified "$current"
  mkdir "$tmp/old" "$tmp/src"
  tar -xf "$tmp/linux-$current.tar.xz" -C "$tmp/old" || die "cannot unpack linux-$current.tar.xz"
  tar -xf "$tmp/linux-$latest.tar.xz" -C "$tmp/src" || die "cannot unpack linux-$latest.tar.xz"
  old_tree="$tmp/old/linux-$current"
  tree="$tmp/src/linux-$latest"
  # full old configuration, so only symbols new to the series are listed
  cp "$defconfig" "$old_tree/.config"
  kmake "$old_tree" olddefconfig >&2 || die "make olddefconfig failed (linux-$current)"
  cp "$old_tree/.config" "$tree/.config"
  kmake "$tree" listnewconfig >"$tmp/newsyms" || die "make listnewconfig failed"
  kmake "$tree" olddefconfig >&2 || die "make olddefconfig failed"
  # a driver that the new series builds in by default becomes a module
  guix shell -m "$repo/manifest-kernel.scm" -- bash "$repo/scripts/modules-by-default.sh" "$tree" >&2 ||
    die "modules-by-default.sh failed (linux-$latest)"
  kmake "$tree" savedefconfig >&2 || die "make savedefconfig failed"
  [[ -s "$tree/defconfig" ]] || die "savedefconfig produced no defconfig"
  new_defconfig="$tree/defconfig"
  # report the new symbols with the values they ended with
  awk '
    FILENAME == ARGV[1] {
      if (match($0, /^CONFIG_[A-Za-z0-9_]+=/)) final[substr($0, 1, RLENGTH - 1)] = $0
      next
    }
    match($0, /^CONFIG_[A-Za-z0-9_]+=/) {
      s = substr($0, 1, RLENGTH - 1)
      print (s in final) ? final[s] : s "=n"
      next
    }
    { print }
  ' "$tree/.config" "$tmp/newsyms" >"$tmp/newsyms.final"
  if [[ -n "$save_dir" ]]; then
    mkdir -p -- "$save_dir"
    cp "$old_tree/.config" "$save_dir/old.config"
    cp "$tree/.config" "$save_dir/new.config"
  fi
fi

# Everything checked: stage both files next to their targets, then move them.
scm_new=$(mktemp "$pkg_dir/.linux.scm.XXXXXX")
sig_dir="$repo/keys/signatures"
mkdir -p "$sig_dir"
sig_new=$(mktemp "$sig_dir/.linux-$latest.tar.sign.XXXXXX")
trap 'rm -f "$scm_new" "${def_new:-}" "$sig_new"; cleanup' EXIT
cp "$tmp/linux-$latest.tar.sign" "$sig_new"
chmod 644 "$sig_new"
sed -e "s/^(define %linux-version \"[^\"]*\")\$/(define %linux-version \"$latest\")/" \
    -e "s/^(define %linux-hash \"[^\"]*\")\$/(define %linux-hash \"$hash\")/" \
    "$scm" >"$scm_new"
chmod --reference="$scm" "$scm_new"
if [[ -n "$new_defconfig" ]]; then
  def_new=$(mktemp "$(dirname "$defconfig")/.defconfig.XXXXXX")
  cp "$new_defconfig" "$def_new"
  chmod --reference="$defconfig" "$def_new"
  echo "New symbols in the new series:"
  cat "$tmp/newsyms.final"
  mv "$def_new" "$defconfig"
  def_new=
fi
mv "$sig_new" "$sig_dir/linux-$latest.tar.sign"
mv "$scm_new" "$scm"
echo "updated to $latest ($hash)"

if ((build)); then
  export_build_cores || exit
  start=$SECONDS
  if out=$(guix build -L "$repo/channel" linux-thinkpad-p14s-gen1-amd); then
    echo "$out"
    echo "build ok: elapsed time: $((SECONDS - start))s"
  else
    echo "build failed after $((SECONDS - start))s; updated files kept" >&2
    exit 1
  fi
fi
