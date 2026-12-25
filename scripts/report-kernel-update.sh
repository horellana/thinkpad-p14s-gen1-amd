#!/usr/bin/env bash
# Usage: report-kernel-update.sh stopped VERSION|- STEP RUN_URL maintained|ended|unlisted [LOST_FILE]
#        report-kernel-update.sh resolved VERSION
#        report-kernel-update.sh failed
# Tells the maintainer through GitHub issues (gh, GH_TOKEN) that an automatic
# kernel update stopped.  "stopped" opens one issue per version, or per series
# when LOST_FILE (blocked.txt of prepare-kernel-update.sh) lists lost options.
# The title of an ended or unlisted series has a suffix saying so, so that it is
# told although an earlier issue is open.
# "resolved" closes the issues up to VERSION.  "failed" prints the versions with
# an open issue.  The repository is public, so only issues opened by the workflow
# count.
set -euo pipefail
export LC_ALL=C

bot=app/github-actions
version_re='^[1-9][0-9]{0,3}\.(0|[1-9][0-9]{0,3})(\.[1-9][0-9]{0,3})?$'
check_failed_title="linux update check failed"
# the only suffixes of a version or series title
suffix_re='( \(packaged series (ended|not listed)\))?'

die() {
  echo "error: $*" >&2
  exit 1
}

usage() {
  cat >&2 <<USAGE
usage: ${0##*/} stopped VERSION|- STEP RUN_URL maintained|ended|unlisted [LOST_FILE]
       ${0##*/} resolved VERSION
       ${0##*/} failed
USAGE
  exit 2
}

# Prints "<number><TAB><title>" for each open issue of the workflow.
open_issues() {
  timeout 120 gh issue list --state open --limit 100000 --json number,title,author \
    --jq ".[] | select(.author.login == \"$bot\") | \"\\(.number)\\t\\(.title)\""
}

# at_most A B: version A is B or an earlier one; a missing part counts as 0.
at_most() {
  local -a a b
  local i
  IFS=. read -ra a <<<"$1"
  IFS=. read -ra b <<<"$2"
  for i in 0 1 2; do
    ((${a[i]:-0} == ${b[i]:-0})) || { ((${a[i]:-0} < ${b[i]:-0})); return; }
  done
}

# title_version TITLE: the version of a "linux V update stopped" title, with or
# without a suffix.
title_version() {
  local v
  [[ $1 =~ ^linux\ ([^ ]+)\ update\ stopped$suffix_re$ ]] || return
  v=${BASH_REMATCH[1]}
  [[ $v =~ $version_re ]] && echo "$v"
}

stopped() { # VERSION|- STEP RUN_URL STATUS [LOST_FILE]
  local version=$1 step=$2 url=$3 status=$4 lost=${5:-}
  local title body note='' suffix='' options issues
  [[ $version == - || $version =~ $version_re ]] || usage
  case "$status" in
    maintained) ;;
    ended)
      note="The packaged series is end of life."
      suffix=" (packaged series ended)"
      ;;
    unlisted)
      note="The packaged series is not listed in releases.json."
      suffix=" (packaged series not listed)"
      ;;
    *) usage ;;
  esac

  if [[ $version == - ]]; then
    [[ -z "$lost" ]] || usage
    title=$check_failed_title
    body="The check for a linux update stopped at the step $step."
  else
    title="linux $version update stopped"
    body="The automatic update to linux $version stopped at the step $step."
  fi
  if [[ -n "$lost" ]]; then
    [[ -f "$lost" && -r "$lost" && -s "$lost" ]] || die "no lost options in $lost"
    # prepare-kernel-update.sh writes the version first
    options=$(<"$lost")
    options=${options#"$version"$'\n'}
    ! command grep -qvE '^lost CONFIG_[A-Za-z0-9_]+ (gone|off)$' <<<"$options" ||
      die "$lost has a line that is not a lost option"
    options=${options//lost /- }
    title="linux series $(cut -d. -f1,2 <<<"$version") update stopped"
    body+=$'\n\n'"The new series would lose these options:"$'\n\n'"$options"
  fi
  [[ $title == "$check_failed_title" ]] || title+=$suffix
  [[ -z "$note" ]] || body+=$'\n\n'"$note"
  body+=$'\n\n'"Run: $url"

  issues=$(open_issues) || die "cannot list issues"
  command grep -qxF -- "$title" <<<"$(cut -f2- <<<"$issues")" && return
  timeout 60 gh issue create --title "$title" --body "$body" >/dev/null ||
    die "cannot create issue: $title"
}

resolved() { # VERSION
  local version=$1 issues number title found rc=0
  [[ $version =~ $version_re ]] || usage
  issues=$(open_issues) || die "cannot list issues"
  while IFS=$'\t' read -r number title; do
    if [[ $title =~ ^linux\ series\ ([0-9]{1,4}\.[0-9]{1,4})\ update\ stopped$suffix_re$ ]]; then
      at_most "${BASH_REMATCH[1]}" "$(cut -d. -f1,2 <<<"$version")" || continue
    elif found=$(title_version "$title"); then
      at_most "$found" "$version" || continue
    elif [[ $title != "$check_failed_title" ]]; then
      continue
    fi
    timeout 60 gh issue close "$number" </dev/null >/dev/null || {
      echo "error: cannot close issue $number: $title" >&2
      rc=1
    }
  done <<<"$issues"
  return "$rc"
}

failed() {
  local issues title
  issues=$(open_issues) || die "cannot list issues"
  while IFS=$'\t' read -r _ title; do
    title_version "$title" || true
  done <<<"$issues"
}

case "${1:-}" in
  stopped) (($# == 5 || $# == 6)) || usage ;;
  resolved) (($# == 2)) || usage ;;
  failed) (($# == 1)) || usage ;;
  *) usage ;;
esac
"$@"
