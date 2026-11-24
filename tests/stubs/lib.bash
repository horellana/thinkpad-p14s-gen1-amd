# shellcheck shell=bash
# Shared helpers for the command stubs in tests/stubs/.
#
# Log format: one line per call in "$STUB_LOG", "<stub-name> <arg> <arg> ...",
# arguments joined by single spaces. Without STUB_LOG nothing is logged.

STUB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# stub_log NAME ARGS...
stub_log() {
  local name=$1
  shift
  [[ -n "${STUB_LOG:-}" ]] || return 0
  printf '%s' "$name" >>"$STUB_LOG"
  if (($# > 0)); then
    printf ' %s' "$@" >>"$STUB_LOG"
  fi
  printf '\n' >>"$STUB_LOG"
}

# stub_real NAME: print the path of the first NAME on PATH outside STUB_DIR.
stub_real() {
  local name=$1 dir old_ifs=$IFS
  IFS=:
  for dir in $PATH; do
    [[ -n "$dir" && "$(cd "$dir" 2>/dev/null && pwd)" != "$STUB_DIR" ]] || continue
    if [[ -x "$dir/$name" && ! -d "$dir/$name" ]]; then
      IFS=$old_ifs
      printf '%s\n' "$dir/$name"
      return 0
    fi
  done
  IFS=$old_ifs
  return 1
}

# stub_nix_base32_sha256 FILE: sha256 of FILE as 52-char nix-base32 (Guix alphabet).
stub_nix_base32_sha256() {
  local file=$1 hex bytes=() i n b j c lo hi out=''
  local alphabet=0123456789abcdfghijklmnpqrsvwxyz
  hex=$(sha256sum "$file") || return 1
  hex=${hex%% *}
  for ((i = 0; i < 32; i++)); do
    bytes[i]=$((16#${hex:i*2:2}))
  done
  for ((n = 51; n >= 0; n--)); do
    b=$((n * 5))
    i=$((b / 8))
    j=$((b % 8))
    lo=$((bytes[i] >> j))
    hi=0
    if ((i < 31)); then
      hi=$((bytes[i + 1] << (8 - j)))
    fi
    c=$(((lo | hi) & 31))
    out+=${alphabet:c:1}
  done
  printf '%s\n' "$out"
}
