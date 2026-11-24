#!/usr/bin/env bash
# Check a kernel .config against a list of required options.
#
# Usage: check-required-options.sh <required-options.txt> <.config>
#
# List format, one option per line:
#   CONFIG_NAME=value   the .config must hold exactly this value (strings
#                       compared with their quotes, as in .config); y is not m
#   CONFIG_NAME=n       the option must be absent or "# CONFIG_NAME is not set"
# Blank lines and lines starting with '#' are ignored; anything else is an error.
#
# Exit status: 0 all options match, 1 at least one mismatch (one stderr line
# each), 2 usage or format error.
set -euo pipefail

usage() {
  echo "usage: ${0##*/} <required-options.txt> <.config>" >&2
  exit 2
}

[[ $# -eq 2 ]] || usage
list=$1
config=$2

[[ -f "$list" && -r "$list" ]] || { echo "cannot read list: $list" >&2; exit 2; }
[[ -f "$config" && -r "$config" ]] || { echo "cannot read config: $config" >&2; exit 2; }

# First pass: validate the whole list so a format error wins over mismatches.
entries=0
lineno=0
while IFS= read -r line || [[ -n "$line" ]]; do
  lineno=$((lineno + 1))
  [[ "$line" =~ ^[[:space:]]*(#.*)?$ ]] && continue
  if [[ ! "$line" =~ ^CONFIG_[A-Z0-9_]+=.+$ ]]; then
    echo "malformed line $lineno in $list: $line" >&2
    exit 2
  fi
  entries=$((entries + 1))
done <"$list"

if [[ $entries -eq 0 ]]; then
  echo "no required options in $list" >&2
  exit 2
fi

# Second pass: compare each entry with the .config.
failed=0
while IFS= read -r line || [[ -n "$line" ]]; do
  [[ "$line" =~ ^[[:space:]]*(#.*)?$ ]] && continue
  name=${line%%=*}
  expected=${line#*=}
  found=$(command grep -E -m1 "^${name}=" "$config" || true)
  if [[ -n "$found" ]]; then
    found=${found#*=}
  else
    found="unset"
  fi
  if [[ "$expected" == n ]]; then
    [[ "$found" == unset ]] && continue
  elif [[ "$found" == "$expected" ]]; then
    continue
  fi
  echo "missing required option: $name (expected $expected, found $found)" >&2
  failed=1
done <"$list"

exit "$failed"
