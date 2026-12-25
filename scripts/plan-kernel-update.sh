#!/usr/bin/env bash
# Usage: plan-kernel-update.sh
# The outputs of the job plan of kernel-update.yml, for $GITHUB_OUTPUT: base
# (the commit the whole run works on), packaged, status, candidates (on one
# line) and plan (what pick-kernel-update.sh printed).  GH_TOKEN reads the
# issues.
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

base=$(git -C "$repo" rev-parse HEAD)
failed=$("$repo/scripts/report-kernel-update.sh" failed)
# every line of the plan is checked there: only versions get through
plan=$(KERNEL_UPDATE_FAILED_VERSIONS=$failed "$repo/scripts/pick-kernel-update.sh")
candidates=$(sed -n 's/^candidate [a-z]* //p' <<<"$plan")

echo "base=$base"
echo "packaged=$(sed -n 's/^packaged //p' <<<"$plan")"
echo "status=$(sed -n 's/^status //p' <<<"$plan")"
echo "candidates=${candidates//$'\n'/ }"
printf 'plan<<END_OF_PLAN\n%s\nEND_OF_PLAN\n' "$plan"
