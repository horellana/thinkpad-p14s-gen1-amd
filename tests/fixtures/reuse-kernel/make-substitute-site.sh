#!/usr/bin/env bash
# Stand-in for scripts/make-substitute-site.sh in the copied tree of
# tests/unit/reuse-kernel.bats. It records what it was given and, unless
# RK_SITE_STATUS is non-zero, lays out a token site.
set -euo pipefail

printf 'site %s\n' "$*" >>"$STUB_LOG"
printf '%s\n' "$@" >"$RK_REC/site.args"
[[ $# -eq 4 ]] || exit 2
printf '%s\n' "${SUBSTITUTE_PUBLIC_KEY-}" >"$RK_REC/site.public-key-path"
printf '%s\n' "${SUBSTITUTE_CONFIRMED_HASH-}" >"$RK_REC/site.confirmed-hash"
[[ ! -f "${SUBSTITUTE_PUBLIC_KEY-}" ]] ||
  cp "$SUBSTITUTE_PUBLIC_KEY" "$RK_REC/site.public-key"
[[ ! -f "$2" ]] || {
  stat -c %a "$2" >"$RK_REC/site.key-mode"
  cp "$2" "$RK_REC/site.key"
}
[[ ! -d "$1" ]] || cp -R "$1" "$RK_REC/site.input"
live=${4#file://}
if [[ "$4" != file://* || ! -d "$live" || -n "$(ls -A "$live")" ]]; then
  : >"$RK_REC/site.live-not-empty"
fi
if [[ -e "$3" && -n "$(ls -A "$3")" ]]; then : >"$RK_REC/site.out-not-empty"; fi
if [[ "${RK_SITE_STATUS:-0}" != 0 ]]; then
  echo "make-substitute-site: the archive's hash is not the description's" >&2
  exit "$RK_SITE_STATUS"
fi
mkdir -p "$3"
echo 'StoreDir: /gnu/store' >"$3/nix-cache-info"
echo "noise from the site script"
