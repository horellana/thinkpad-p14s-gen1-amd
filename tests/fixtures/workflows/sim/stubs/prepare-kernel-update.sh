#!/usr/bin/env bash
# prepare-kernel-update.sh PLAN_FILE OUT_DIR, as SIM_PREPARE and SIM_VERSION
# say.
set -euo pipefail
# shellcheck source=tests/fixtures/workflows/sim/stubs/lib.bash
. "$(dirname "${BASH_SOURCE[0]}")/sim-stub-lib.bash"
record prepare "$@"
(($# == 2)) || refuse "usage"
v='[1-9][0-9]{0,3}\.(0|[1-9][0-9]{0,3})(\.[1-9][0-9]{0,3})?'
nl=$'\n'
plan_re="^packaged $v${nl}status (maintained|ended|unlisted)"
plan_re+="(${nl}candidate series $v)?(${nl}candidate point $v)?\$"
plan=$(<"$1")
[[ $plan =~ $plan_re ]] || refuse "malformed plan: $plan"
candidates=$(sed -n 's/^candidate [a-z]* //p' <<<"$plan")
[[ -n "$candidates" ]] || refuse "no candidate in the plan"
out=$2
[[ ! -e "$out" || -z "$(ls -A -- "$out")" ]] || refuse "not empty: $out"
[[ "$SIM_PREPARE" != fail ]] || refuse "told to fail"
[[ "$SIM_JOB" != "$SIM_FAIL" ]] || refuse "told to fail"
mkdir -p "$out"
first=$(head -n 1 <<<"$candidates")
version=$first
case "$SIM_PREPARE" in
  blocked | only-blocked | blocked-fail)
    printf '%s\nlost CONFIG_ALPHA gone\nlost CONFIG_BETA off\n' "$first" >"$out/blocked.txt"
    [[ "$SIM_PREPARE" != only-blocked ]] || exit 3
    [[ "$SIM_PREPARE" != blocked-fail ]] || refuse "the point release failed"
    version=$(sed -n 2p <<<"$candidates")
    [[ -n "$version" ]] || exit 3
    ;;
esac
# another version than the first candidate: the patch is for it when it is one,
# so that only the check against plan's candidates can tell
if [[ $SIM_VERSION =~ ^$v$ ]]; then
  version=$SIM_VERSION
fi
work=$(mktemp -d)
git clone -q "$repo" "$work/clone"
sed -i -e "s/^(define %linux-version \"[^\"]*\")\$/(define %linux-version \"$version\")/" \
  -e "s/^(define %linux-hash \"[^\"]*\")\$/(define %linux-hash \"$SIM_NEW_HASH\")/" \
  "$work/clone/channel/thinkpad-p14s-gen1-amd/packages/linux.scm"
echo sig >"$work/clone/keys/signatures/linux-$version.tar.sign"
git -C "$work/clone" add -A
git -C "$work/clone" diff --cached --binary --no-renames HEAD >"$out/update.patch"
rm -rf "$work"
if [[ "$SIM_PREPARE" == hostile ]]; then
  # shellcheck disable=SC2016 # the shell text is the point
  printf '%s; touch %s; $(touch %s)\n' "$version" "$SIM/pwned" "$SIM/pwned" >"$out/version"
elif [[ -n "$SIM_VERSION" ]]; then
  # a candidate list of prepare's own must not count
  printf 'candidate point %s\n' "$SIM_VERSION" >"$out/plan"
  [[ "$SIM_VERSION" == - ]] || printf '%s\n' "$SIM_VERSION" >"$out/version"
else
  echo "$version" >"$out/version"
fi
