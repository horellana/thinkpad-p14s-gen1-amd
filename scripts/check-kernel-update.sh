#!/usr/bin/env bash
# Usage: check-kernel-update.sh PATCH VERSION
# Decides whether the kernel update in PATCH may be signed by the bot.  The
# patch is applied to HEAD in a temporary index and the resulting tree is
# judged, never the patch text.  Allowed: the version and hash lines of
# linux.scm, the new keys/signatures/linux-VERSION.tar.sign and, when x.y
# changes, the defconfig; all as regular 100644 files.  A line that the
# defconfig gains may only set y, m or a number, or unset an option.  Prints
# "tree <id>", the tree that was checked.  Exits 1 on refusal and 2 on usage.
# The working tree, the index and the refs are left alone.
set -euo pipefail
export LC_ALL=C

die() {
  echo "refused: $*" >&2
  exit 1
}

version_re='^[1-9][0-9]{0,3}\.(0|[1-9][0-9]{0,3})(\.[1-9][0-9]{0,3})?$'
if (($# != 2)) || [[ ! $2 =~ $version_re ]]; then
  echo "usage: ${0##*/} PATCH VERSION" >&2
  exit 2
fi
patch=$1 version=$2
[[ -f "$patch" && -r "$patch" && -s "$patch" ]] || die "no patch in $patch"

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
pkg=channel/thinkpad-p14s-gen1-amd/packages
scm=$pkg/linux.scm
defconfig=$pkg/aux-files/p14s-gen1-amd.defconfig
signature=keys/signatures/linux-$version.tar.sign

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Nothing from the caller's environment or configuration may change what the
# patch produces.
unset "${!GIT_@}"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_NO_REPLACE_OBJECTS=1
export GIT_INDEX_FILE="$tmp/index"
g() { git -C "$repo" -c core.hooksPath=/dev/null "$@"; }

g read-tree HEAD || die "cannot read HEAD"
g apply --cached --whitespace=nowarn <"$patch" || die "the patch does not apply to HEAD"
tree=$(g write-tree) || die "cannot write the tree"

blob() { g cat-file blob "$1:$scm"; } # TREE-ISH
definition() { sed -n "s/^(define $1 \"\\([^\"]*\\)\")\$/\\1/p" "$2"; } # NAME FILE

blob HEAD >"$tmp/old.scm" || die "no $scm in HEAD"
old_version=$(definition %linux-version "$tmp/old.scm")
[[ $old_version =~ $version_re ]] || die "cannot read %linux-version in HEAD"

newer() { # A B: A is a later version than B
  local -a a b
  local i
  IFS=. read -ra a <<<"$1"
  IFS=. read -ra b <<<"$2"
  for i in 0 1 2; do
    ((${a[i]:-0} == ${b[i]:-0})) || { ((${a[i]:-0} > ${b[i]:-0})); return; }
  done
  return 1
}
newer "$version" "$old_version" || die "$version is not newer than $old_version"

series_change=0
[[ $(cut -d. -f1,2 <<<"$version") == "$(cut -d. -f1,2 <<<"$old_version")" ]] || series_change=1

# every difference between HEAD and the tree, with raw modes and no renames
g diff-tree -r -z --raw --no-renames --ignore-submodules=none HEAD "$tree" >"$tmp/diff" ||
  die "cannot compare the tree with HEAD"
seen_scm=0 seen_signature=0 seen_defconfig=0
while IFS= read -r -d '' meta && IFS= read -r -d '' path; do
  read -r old_mode new_mode _ _ status <<<"${meta#:}"
  case "$status $old_mode $new_mode $path" in
    "M 100644 100644 $scm") seen_scm=1 ;;
    "A 000000 100644 $signature") seen_signature=1 ;;
    "M 100644 100644 $defconfig")
      ((series_change)) || die "$defconfig changes in a point release"
      seen_defconfig=1
      ;;
    *) die "$(printf 'not an allowed change: %s %s -> %s %q' "$status" "$old_mode" "$new_mode" "$path")" ;;
  esac
done <"$tmp/diff"
((seen_scm)) || die "$scm does not change"
((seen_signature)) || die "$signature is not added"

# linux.scm must be HEAD's, byte for byte, with only the two values replaced
blob "$tree" >"$tmp/new.scm" || die "cannot read the new $scm"
old_hash=$(definition %linux-hash "$tmp/old.scm")
hash=$(definition %linux-hash "$tmp/new.scm")
[[ $hash =~ ^[0-9a-df-np-sv-z]{52}$ ]] || die "malformed %linux-hash"
[[ $hash != "$old_hash" ]] || die "%linux-hash does not change"
sed -e "s/^(define %linux-version \"[^\"]*\")\$/(define %linux-version \"$version\")/" \
  -e "s/^(define %linux-hash \"[^\"]*\")\$/(define %linux-hash \"$hash\")/" \
  "$tmp/old.scm" >"$tmp/expected.scm"
cmp -s "$tmp/expected.scm" "$tmp/new.scm" ||
  die "$scm changes in more than the version and hash lines"

if ((seen_defconfig)); then
  g cat-file blob "$tree:$defconfig" >"$tmp/defconfig" || die "cannot read the new $defconfig"
  [[ -s "$tmp/defconfig" ]] || die "$defconfig is empty"
  # A new text value could add a kernel command line or a file to build in.
  g cat-file blob "HEAD:$defconfig" >"$tmp/old.defconfig" || die "no $defconfig in HEAD"
  command grep -axvF -f "$tmp/old.defconfig" "$tmp/defconfig" >"$tmp/added" || (($? == 1)) ||
    die "cannot compare $defconfig with HEAD's"
  if command grep -avE '^(CONFIG_[A-Za-z0-9_]+=(y|m|[0-9]+|0x[0-9a-fA-F]+)|# CONFIG_[A-Za-z0-9_]+ is not set)$' \
    "$tmp/added" >/dev/null; then
    die "$defconfig gains a line that is not y, m, a number or unset"
  fi
fi

echo "tree $tree"
