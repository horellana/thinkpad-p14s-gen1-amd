#!/usr/bin/env bash
# Turn every built-in option of SOURCE_DIR/.config that can be a module into
# one, except those listed in builtin-options.list. SOURCE_DIR is a kernel
# source tree or an out-of-tree output directory. Converting twice changes
# nothing. regenerate-defconfig.sh also sources this file for merge_config.
set -euo pipefail

# merge_config FRAGMENT CONFIG WORKDIR: merge FRAGMENT into CONFIG in place; a
# symbol set in the fragment replaces any earlier setting.
merge_config() {
  awk '
    function sym(line) {
      if (match(line, /^CONFIG_[A-Za-z0-9_]+=/)) return substr(line, 1, RLENGTH - 1)
      if (match(line, /^# CONFIG_[A-Za-z0-9_]+ is not set$/)) return substr(line, 3, RLENGTH - 13)
      return ""
    }
    FILENAME == ARGV[1] { s = sym($0); if (s != "") { merged[s] = 1; order[++n] = $0 } ; next }
    { s = sym($0); if (s == "" || !(s in merged)) print }
    END { for (i = 1; i <= n; i++) print order[i] }
  ' "$1" "$2" >"$3/merged.config"
  cp "$3/merged.config" "$2"
}

# Sourced: only the function is wanted.
[[ ${BASH_SOURCE[0]} == "$0" ]] || return 0

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
list=$repo_root/builtin-options.list

die() {
  echo "modules-by-default: $*" >&2
  exit 1
}

(($# == 1)) || { echo "usage: ${0##*/} SOURCE_DIR" >&2; exit 2; }
source_dir=$1
config=$source_dir/.config
[[ -f $config ]] || die "no configuration: $config"
[[ -f $list ]] || die "list of built-in options not found: $list"

# Each line is "NAME reason". Option names are upper case, but for the "x" of
# sizes such as FONT_8x16.
names=()
number=0
while read -r name reason || [[ -n $name ]]; do
  number=$((number + 1))
  [[ -n $name && $name != '#'* ]] || continue
  [[ $name =~ ^[A-Z0-9][A-Z0-9_x]*$ && $name != CONFIG_* && -n $reason ]] ||
    die "$list:$number: expected 'NAME reason', without CONFIG_: $name $reason"
  names+=("$name")
done <"$list"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# run_make TARGET: stdin is closed so conf takes the default answers.
run_make() {
  make -C "$source_dir" "$1" >&2 </dev/null || die "make $1 failed in $source_dir"
}

run_make olddefconfig
cp "$config" "$work/previous.config"
run_make yes2modconfig

# The modules go over the previous configuration, so that the sub-options of a
# listed option, which yes2modconfig dropped, come back.
sed -n '/^CONFIG_[A-Za-z0-9_]*=m$/p' "$config" >"$work/modules.config"
for name in "${names[@]}"; do
  echo "CONFIG_$name=y"
done >"$work/listed.config"
cp "$work/previous.config" "$config"
merge_config "$work/modules.config" "$config" "$work"
merge_config "$work/listed.config" "$config" "$work"
run_make olddefconfig

missing=()
for name in "${names[@]}"; do
  command grep -qx "CONFIG_$name=y" "$config" || missing+=("$name")
done
((${#missing[@]} == 0)) || die "listed options that did not end built in: ${missing[*]}"
