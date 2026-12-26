#!/usr/bin/env bash
# Regenerate the P14s Gen 1 AMD kernel defconfig.
#
# Starts from Guix's own linux-libre x86_64 config, turns built-in drivers into
# modules (modules-by-default.sh), trims it to the modules in use (modprobed-db
# plus keep-modules.list; skipped with --keep-unused), merges trim.config and
# writes the minimal defconfig into the channel. The repo file is replaced only
# when every step succeeded.
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
defconfig_rel=channel/thinkpad-p14s-gen1-amd/packages/aux-files/p14s-gen1-amd.defconfig
keep_list=$repo_root/keep-modules.list
trim_config=$repo_root/trim.config
defconfig=$repo_root/$defconfig_rel
convert=$repo_root/scripts/modules-by-default.sh

# shellcheck source=scripts/modules-by-default.sh
. "$convert"

usage() {
  echo "usage: ${0##*/} (--modules FILE | --keep-unused) --source DIR [--base FILE]" >&2
  exit 2
}

die() {
  echo "regenerate-defconfig: $*" >&2
  exit 1
}

modules=
keep_unused=0
source_dir=
base=
while (($#)); do
  case $1 in
    --modules) (($# >= 2)) || usage; modules=$2; shift 2 ;;
    --keep-unused) keep_unused=1; shift ;;
    --source) (($# >= 2)) || usage; source_dir=$2; shift 2 ;;
    --base) (($# >= 2)) || usage; base=$2; shift 2 ;;
    *) usage ;;
  esac
done
[[ -n $source_dir ]] || usage
# Exactly one of the two.
if ((keep_unused)); then
  [[ -z $modules ]] || usage
else
  [[ -n $modules ]] || usage
fi

# Default base: the newest <series>-x86_64.conf shipped with the Guix in use.
if [[ -z $base ]]; then
  linux_scm=$(readlink -f "$HOME/.config/guix/current/share/guile/site/3.0/gnu/packages/linux.scm" 2>/dev/null || true)
  [[ -n $linux_scm ]] || die "cannot locate Guix gnu/packages/linux.scm; pass --base"
  base=$(find "$(dirname "$linux_scm")/aux-files/linux-libre" -name '*-x86_64.conf' 2>/dev/null | sort -V | tail -n1 || true)
  [[ -n $base ]] || die "no <series>-x86_64.conf found next to $linux_scm; pass --base"
fi

if ((!keep_unused)); then
  [[ -f $modules ]] || die "modprobed-db file not found: $modules"
  [[ -f $keep_list ]] || die "keep list not found: $keep_list"
fi
[[ -f $trim_config ]] || die "trim fragment not found: $trim_config"
[[ -f $base ]] || die "base config not found: $base"
[[ -d $source_dir ]] || die "kernel source directory not found: $source_dir"
[[ -f $defconfig ]] || die "defconfig to replace not found: $defconfig"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Union of both lists: comments and blanks dropped, hyphens normalised to
# underscores, duplicates removed. Written in lsmod format (header + names).
normalise() {
  sed -e 's/#.*//' -e 's/[[:space:]]//g' -e 's/-/_/g' "$1" | command grep -v '^$' || true
}
if ((!keep_unused)); then
  normalise "$modules" >"$work/modprobed.names"
  [[ -s $work/modprobed.names ]] || die "no modules listed in $modules"
  {
    echo "Module                  Size  Used by"
    { cat "$work/modprobed.names"; normalise "$keep_list"; } | sort -u | sed 's/$/ 1 0/'
  } >"$work/lsmod"
fi

cp "$base" "$source_dir/.config"
# Drivers that are built in become modules first, so that localmodconfig can
# remove the unused ones.
bash "$convert" "$source_dir"
if ((!keep_unused)); then
  # stdin is closed so conf takes the default answer for new symbols.
  make -C "$source_dir" "LSMOD=$work/lsmod" localmodconfig >&2 </dev/null
fi

# apply_trim: merge the trim fragment, so that it has the last word.
apply_trim() {
  merge_config "$trim_config" "$source_dir/.config" "$work"
  make -C "$source_dir" olddefconfig >&2 </dev/null
}
apply_trim
# A cut can free options that were forced to be built in (Guix's IMA forces the
# TPM drivers): convert and cut again.
bash "$convert" "$source_dir"
apply_trim
make -C "$source_dir" savedefconfig >&2 </dev/null

[[ -s $source_dir/defconfig ]] || die "savedefconfig produced no defconfig"
mv "$source_dir/defconfig" "$work/defconfig.new"
cp "$work/defconfig.new" "$defconfig"
echo "regenerate-defconfig: wrote $defconfig_rel"
