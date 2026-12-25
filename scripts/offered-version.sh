#!/usr/bin/env bash
# Usage: offered-version.sh VERSION_FILE CANDIDATES
# VERSION_FILE comes from the job that unpacked the new kernel, so it is only
# compared: prints "version=<v>" if its text is exactly one of CANDIDATES
# (separated by spaces), and fails otherwise.
set -euo pipefail

(($# == 2)) || { echo "usage: ${0##*/} VERSION_FILE CANDIDATES" >&2; exit 2; }
version=$(<"$1")
read -ra candidates <<<"$2"
for candidate in "${candidates[@]}"; do
  if [[ "$version" == "$candidate" ]]; then
    echo "version=$candidate"
    exit 0
  fi
done
echo "error: the plan did not offer the version of the update" >&2
exit 1
