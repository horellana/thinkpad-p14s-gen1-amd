# shellcheck shell=bash
# GitHub's artifact list for the stand-ins gh and curl of this directory.
# $API_SOURCE URL prints the body of an answer and exits 0 (200), 1 (an HTTP
# error) or 2 (no answer: the request hangs until its time limit).
# Every request is one line "limit<TAB>token<TAB>url<TAB>clock" in $API_LOG:
# limit is the seconds after which the request is given up, or "none"; token is
# "yes" if the request carried $API_TOKEN.

api_clock() { cat "$SIM_JOBDIR/clock"; }

# api_limit SECONDS_OR_EMPTY: the tighter of it and an enclosing timeout.
api_limit() {
  local limit=${1:-none} left
  if [[ -n "${SIM_DEADLINE:-}" ]]; then
    left=$((SIM_DEADLINE - $(api_clock)))
    [[ "$limit" != none ]] && ((limit <= left)) || limit=$left
  fi
  echo "$limit"
}

# api_request LIMIT TOKEN URL: prints the body; returns what $API_SOURCE did.
api_request() {
  local rc=0
  printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$(api_clock)" >>"$API_LOG"
  # a test that gets here too often is a loop without a limit
  (($(wc -l <"$API_LOG") <= 500)) || { kill "$PPID"; exit 99; }
  "$API_SOURCE" "$3" || rc=$?
  if ((rc == 2)) && [[ "$1" != none ]]; then
    "$SIM_FIXTURES/bin/sim-clock" "$1" >/dev/null 2>&1 || true
  fi
  return "$rc"
}
