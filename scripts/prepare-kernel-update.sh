#!/usr/bin/env bash
# Usage: prepare-kernel-update.sh PLAN_FILE OUT_DIR
# Turns the plan printed by pick-kernel-update.sh into OUT_DIR/update.patch and
# OUT_DIR/version.  The candidates are tried in the plan's order, each with
# update-linux.sh --no-build in a fresh clone of HEAD, so the checkout is not
# touched.  A series that would lose an option is written to OUT_DIR/blocked.txt
# (its version and the lost options) and the next candidate is tried.  OUT_DIR
# must be absent or empty.  Exits 3 if only a blocked series was left, 1 on any
# other failure and 2 on usage.  UPDATE_LINUX_* reach update-linux.sh.
set -euo pipefail
export LC_ALL=C

die() {
  echo "error: $*" >&2
  exit 1
}

(($# == 2)) || { echo "usage: ${0##*/} PLAN_FILE OUT_DIR" >&2; exit 2; }
plan_file=$1 out=$2
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
defconfig=channel/thinkpad-p14s-gen1-amd/packages/aux-files/p14s-gen1-amd.defconfig

# the whole plan is checked before anything is fetched
[[ -f "$plan_file" && -r "$plan_file" ]] || die "cannot read $plan_file"
v='[1-9][0-9]{0,3}\.(0|[1-9][0-9]{0,3})(\.[1-9][0-9]{0,3})?'
nl=$'\n'
plan_re="^packaged $v${nl}status (maintained|ended|unlisted)"
plan_re+="(${nl}candidate series $v)?(${nl}candidate point $v)?\$"
plan=$(<"$plan_file")
[[ $plan =~ $plan_re ]] || die "malformed plan in $plan_file"
candidates=$(sed -n 's/^candidate [a-z]* //p' <<<"$plan")
[[ -n "$candidates" ]] || die "no candidate in $plan_file"

if [[ -e "$out" || -L "$out" ]]; then
  [[ -d "$out" && -z "$(ls -A -- "$out")" ]] || die "not an empty directory: $out"
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# the patch does not depend on the caller's git settings
unset "${!GIT_@}"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null

for version in $candidates; do
  work=$tmp/$version
  clone=$work/repo
  git clone -q --template= -- "$repo" "$clone" || die "cannot clone $repo"
  cp "$clone/$defconfig" "$work/defconfig" || die "no $defconfig in HEAD"
  "$clone/scripts/update-linux.sh" --no-build --to "$version" \
    --save-configs "$work/configs" >&2 || die "cannot update to $version"

  # the configurations are saved on a series change only
  if [[ -e "$work/configs/old.config" ]]; then
    compared=0
    "$clone/scripts/compare-kernel-options.sh" \
      "$work/configs/old.config" "$work/configs/new.config" \
      "$clone/ci/accepted-lost-options.txt" "$work/defconfig" >"$work/options" || compared=$?
    cat "$work/options" >&2
    if ((compared == 3)); then
      echo "$version is blocked by lost options" >&2
      mkdir -p -- "$out"
      { echo "$version"; command grep '^lost ' "$work/options"; } >>"$out/blocked.txt"
      continue
    fi
    ((compared == 0)) || die "cannot compare the options of $version"
  fi

  git -C "$clone" add -A
  git -C "$clone" diff --cached --binary --no-renames HEAD >"$work/update.patch"
  "$clone/scripts/check-kernel-update.sh" "$work/update.patch" "$version" >&2 ||
    die "the update to $version may not be signed"
  mkdir -p -- "$out"
  echo "$version" >"$out/version"
  cp "$work/update.patch" "$out/update.patch"
  exit 0
done

echo "no update left: only a blocked series" >&2
exit 3
