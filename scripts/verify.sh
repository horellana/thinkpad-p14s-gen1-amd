#!/usr/bin/env bash
# Run the verification pipeline: unit integration slow build post-build
# system-build vm-a vm-b, stopping at the first failing stage.
#
# Usage: scripts/verify.sh [--from STAGE] [--to STAGE]
#
# Environment:
#   VERIFY_STAGES_DIR   stage executables (default: scripts/stages)
#   VERIFY_RESULTS_DIR  timings directory (default: docs/results)
#   VERIFY_KERNEL_OUT   kernel output; set by the build stage, or preset when
#                       starting after it
set -euo pipefail

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
stages_dir=${VERIFY_STAGES_DIR:-$repo/scripts/stages}
results_dir=${VERIFY_RESULTS_DIR:-$repo/docs/results}
stages=(unit integration slow build post-build system-build vm-a vm-b)

usage() {
  {
    [[ $# -eq 0 ]] || printf 'verify: %s\n' "$*"
    printf 'usage: verify.sh [--from STAGE] [--to STAGE]\n'
    printf 'stages: %s\n' "${stages[*]}"
  } >&2
  exit 2
}

stage_index() { # NAME: print its position, or fail
  local i
  for i in "${!stages[@]}"; do
    if [[ "${stages[$i]}" == "$1" ]]; then
      printf '%s\n' "$i"
      return 0
    fi
  done
  return 1
}

from=0
to=$((${#stages[@]} - 1))
while (($# > 0)); do
  case "$1" in
    --from | --to)
      (($# >= 2)) || usage "$1 needs a stage name"
      idx=$(stage_index "$2") || usage "unknown stage: $2"
      if [[ "$1" == --from ]]; then from=$idx; else to=$idx; fi
      shift 2
      ;;
    *) usage "unknown argument: $1" ;;
  esac
done
((from <= to)) || usage "--from ${stages[$from]} comes after --to ${stages[$to]}"

# Starting after the build stage: the kernel must already be built.
if ((from > 3)) && [[ -z "${VERIFY_KERNEL_OUT:-}" ]]; then
  dry_err=$(mktemp)
  if ! out=$(guix build --dry-run -L "$repo/channel" linux-thinkpad-p14s-gen1-amd 2>"$dry_err") ||
    command grep -q 'would be built' "$dry_err"; then
    rm -f "$dry_err"
    echo "verify: kernel is not built; run the build stage" >&2
    exit 1
  fi
  rm -f "$dry_err"
  VERIFY_KERNEL_OUT=$(printf '%s\n' "$out" | tail -n 1)
  export VERIFY_KERNEL_OUT
fi

mkdir -p "$results_dir"
tsv=$results_dir/verify-$(date -u +%Y%m%dT%H%M%SZ).tsv
printf 'stage\tstatus\tseconds\tstarted_utc\n' >"$tsv"

for ((i = from; i <= to; i++)); do
  s=${stages[$i]}
  printf '==> %s\n' "$s"
  started=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  t0=$SECONDS
  rc=0
  if [[ "$s" == build ]]; then
    log=$(mktemp)
    "$stages_dir/$s" > >(tee "$log") || rc=$?
    wait
    last=$(command grep . "$log" | tail -n 1 || true)
    rm -f "$log"
    if ((rc == 0)); then
      VERIFY_KERNEL_OUT=$last
      export VERIFY_KERNEL_OUT
    fi
  else
    "$stages_dir/$s" || rc=$?
  fi
  secs=$((SECONDS - t0))
  if ((rc == 0)); then
    printf '%s\tpass\t%s\t%s\n' "$s" "$secs" "$started" >>"$tsv"
    printf '%s: pass (%ss)\n' "$s" "$secs"
  else
    printf '%s\tfail\t%s\t%s\n' "$s" "$secs" "$started" >>"$tsv"
    printf 'verify: FAILED at stage %s\n' "$s" >&2
    exit 1
  fi
done
