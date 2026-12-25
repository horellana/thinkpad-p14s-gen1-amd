#!/usr/bin/env bash
# Usage: compare-kernel-options.sh OLD NEW ACCEPTED_FILE DEFCONFIG
# Prints the options that are y or m in the configuration OLD and not in NEW:
#   lost CONFIG_X gone|off      set by DEFCONFIG and not accepted
#   accepted CONFIG_X gone|off  set by DEFCONFIG and listed in ACCEPTED_FILE
#   other CONFIG_X gone|off     not set by DEFCONFIG
# "gone" means absent from NEW, "off" means "is not set".  Exits 3 if anything
# is lost, 1 on unusable input and 2 on usage.
set -euo pipefail
export LC_ALL=C

die() {
  echo "error: $*" >&2
  exit 1
}

(($# == 4)) || { echo "usage: ${0##*/} OLD NEW ACCEPTED_FILE DEFCONFIG" >&2; exit 2; }

# A file with no enabled option is not a configuration; as OLD or DEFCONFIG it
# would let every loss through.
for file in "$1" "$2" "$4"; do
  [[ -f "$file" && -r "$file" ]] || die "cannot read $file"
  command grep -qE '^CONFIG_[A-Za-z0-9_]+=[ym]$' "$file" || die "no enabled option in $file"
done
[[ -f "$3" && -r "$3" ]] || die "cannot read $3"
if command grep -avE '^([[:space:]]*(#.*)?|CONFIG_[A-Za-z0-9_]+)$' "$3" >&2; then
  die "malformed line in $3"
fi

# role=... operands name each file, which also works when one of them is empty.
report=$(awk '
  role == "accepted" { if (/^CONFIG_/) accepted[$0] = 1; next }
  /^# CONFIG_[A-Za-z0-9_]+ is not set$/ { if (role == "new") off[$2] = 1; next }
  /^CONFIG_[A-Za-z0-9_]+=[ym]$/ {
    name = substr($0, 1, length($0) - 2)
    if (role == "old") old[name] = 1
    if (role == "new") new[name] = 1
    if (role == "defconfig") wanted[name] = 1
  }
  END {
    for (name in old) {
      if (name in new) continue
      kind = !(name in wanted) ? "other" : (name in accepted) ? "accepted" : "lost"
      print kind, name, (name in off) ? "off" : "gone"
    }
  }
' role=accepted "$3" role=old "$1" role=new "$2" role=defconfig "$4" | sort) ||
  die "cannot compare $1 and $2"

[[ -z "$report" ]] || printf '%s\n' "$report"
if command grep -q '^lost ' <<<"$report"; then
  exit 3
fi
