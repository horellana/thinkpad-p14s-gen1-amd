# shellcheck shell=bash
# Shared by the stand-in scripts of a simulated run (copied into the fake
# repository as scripts/sim-stub-lib.bash). Every call is one line
# "job<TAB>event<TAB>HEAD<TAB>arguments" in $SIM/log.

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

record() { # EVENT ARGS...
  local event=$1 head
  shift
  head=$(git -C "$repo" rev-parse HEAD 2>/dev/null) || head=''
  local args="$*"
  printf '%s\t%s\t%s\t%s\n' "$SIM_JOB" "$event" "$head" "${args//[$'\t\n']/ }" >>"$SIM/log"
}

refuse() {
  echo "sim stub: $*" >&2
  exit 1
}

need_guix() {
  [[ -e "$SIM_JOBDIR/guix" ]] || refuse "Guix is not installed in job $SIM_JOB"
}

fail_if_asked() {
  [[ "$SIM_JOB" != "$SIM_FAIL" ]] || refuse "job $SIM_JOB is told to fail"
}

# The history and the keyring branch that authenticating the channel needs.
need_history() {
  [[ "$(git -C "$repo" rev-parse --is-shallow-repository)" == false ]] ||
    refuse "the checkout is shallow"
  git -C "$repo" rev-parse -q --verify refs/heads/keyring >/dev/null ||
    refuse "there is no local keyring branch"
}

# The store path of the kernel of this checkout.
store_path() {
  local v h
  v=$(sed -n 's/^(define %linux-version "\([^"]*\)")$/\1/p' \
    "$repo/channel/thinkpad-p14s-gen1-amd/packages/linux.scm")
  h=$(printf '%s' "$v" | sha256sum | tr e z)
  echo "/gnu/store/${h:0:32}-linux-thinkpad-p14s-gen1-amd-$v"
}

repeat() { printf "%${2}s" '' | tr ' ' "$1"; } # CHAR COUNT
