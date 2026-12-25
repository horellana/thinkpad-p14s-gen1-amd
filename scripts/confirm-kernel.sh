#!/usr/bin/env bash
# Looks for a second build of the kernel that DESCRIPTION (kernel.json of
# scripts/export-kernel.sh, for COMMIT) describes, in this order:
#   site          the narinfo offered by SITE_URL, signed by the public key
#   pull-request  the artifact of a passed pull request run of kernel-build.yml
#                 for COMMIT
#   build         its own build, from the official substitute servers only
# Prints "nar_hash=..." and "source=..." once one gives the same hash for the
# same store path. Exit status: 0 confirmed; 1 bad input or no confirmation
# possible; 3 the hashes differ, which is final. Nothing on stdout on failure.
# What is missing, fails or is unsigned on the site neither confirms nor blocks.
#
# SUBSTITUTE_PUBLIC_KEY overrides keys/substitutes.pub.
# KERNEL_BUILD_CORES overrides the cores of the build.
# Needs guix, gh (GH_TOKEN, GITHUB_REPOSITORY), jq, curl and timeout on PATH.
set -euo pipefail

die() {
  echo "confirm-kernel: $*" >&2
  exit 1
}

note() { echo "confirm-kernel: $*" >&2; }

usage="usage: scripts/confirm-kernel.sh DESCRIPTION COMMIT SITE_URL"

[[ $# -eq 3 ]] || die "$usage"
description=$1 commit=$2 site_url=${3%/}
[[ "$commit" =~ ^[0-9a-f]{40}$ ]] || die "not a commit: '$commit'; $usage"
[[ "$site_url" =~ ^(https|http|file):// ]] || die "not a site URL: '$3'; $usage"
protocol=${BASH_REMATCH[1]}

for tool in guix gh jq curl timeout; do
  command -v "$tool" >/dev/null || die "missing tool: $tool"
done

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
public=${SUBSTITUTE_PUBLIC_KEY:-$repo/keys/substitutes.pub}
[[ -f "$public" && -r "$public" ]] || die "no public key: $public"
# shellcheck source=scripts/lib/build-cores.sh
. "$repo/scripts/lib/build-cores.sh"
export_build_cores || exit 1

hash_re='[0-9a-df-np-sv-z]{32}'
kernel_re="^/gnu/store/($hash_re)-linux-thinkpad-p14s-gen1-amd-[0-9]+(\.[0-9]+)*\$"

# read_description FILE: "STORE_PATH NAR_HASH" of a well-formed kernel.json.
read_description() {
  jq -ers --arg hash_re "$hash_re" '
    def matches($re): type == "string" and test("\\A(?:" + $re + ")\\z");
    if length == 1 and (.[0]
      | type == "object"
        and (.store_path | matches("/gnu/store/" + $hash_re + "-[0-9a-zA-Z+._?=-]+"))
        and (.nar_hash | matches("sha256:[0-9a-df-np-sv-z]{52}")))
    then .[0] | "\(.store_path) \(.nar_hash)"
    else error("invalid description") end' "$1"
}

[[ -f "$description" ]] || die "no description: $description"
described=$(read_description "$description") || die "invalid description: $description"
read -r store_path nar_hash <<<"$described"
[[ "$store_path" =~ $kernel_re ]] || die "not the kernel package: $store_path"
store_hash=${BASH_REMATCH[1]}
jq -e --arg commit "$commit" '.commit == $commit' "$description" >/dev/null ||
  die "the description is not of commit $commit"

work=''
trap '[[ -z "$work" ]] || rm -rf "$work"' EXIT
work=$(mktemp -d "${TMPDIR:-/tmp}/confirm-kernel.XXXXXX")

# confirmed SOURCE: print the result and stop.
confirmed() {
  printf 'nar_hash=%s\nsource=%s\n' "$nar_hash" "$1"
  exit 0
}

# differs WHERE HASH: stop; no other source is asked.
differs() {
  note "the hashes of $store_path differ: described $nar_hash, $1 has $2"
  exit 3
}

# field NAME FILE: the value of the only NAME line of a narinfo.
field() {
  [[ "$(command grep -c "^$1:" "$2")" -eq 1 ]] && sed -n "s/^$1: //p" "$2"
}

# Each check_* returns when its source says nothing.
check_site() {
  local narinfo=$work/site.narinfo path hash
  curl --silent --show-error --fail --globoff --proto "=$protocol" \
    --connect-timeout 20 --max-time 60 --max-filesize 65536 \
    --output "$narinfo" "$site_url/$store_hash.narinfo" || return 0
  [[ "$(stat -c %s "$narinfo")" -le 65536 ]] || return 0
  guix repl -- "$repo/scripts/lib/substitute-narinfo.scm" \
    verify "$public" "$narinfo" >&2 || return 0
  path=$(field StorePath "$narinfo") || return 0
  [[ "$path" == "$store_path" ]] || return 0
  hash=$(field NarHash "$narinfo") || return 0
  [[ "$hash" == "$nar_hash" ]] || differs "the site" "$hash"
  confirmed site
}

# A different hash in any run read is final. An equal one confirms only if every
# listed run was read and agreed: one not read, or beyond the fifth, could
# differ.
check_pull_request() {
  local repository=${GITHUB_REPOSITORY:-} runs list ids id dir other path hash equal=0 unread=0
  [[ "$repository" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || return 0
  runs=$(timeout -k 10 60 gh api "repos/$repository/actions/workflows/kernel-build.yml/runs?event=pull_request&head_sha=$commit&status=success&per_page=20") ||
    return 0
  # The query already filters, but each run is checked again.
  list=$(jq -ers --arg sha "$commit" '
    if length == 1 and (.[0].workflow_runs | type == "array")
    then [.[0].workflow_runs[]
          | select(.head_sha == $sha and .event == "pull_request"
                   and .status == "completed" and .conclusion == "success"
                   and .path == ".github/workflows/kernel-build.yml")
          | .id | tostring | select(test("\\A[0-9]+\\z"))]
         | join(" ")
    else error("not a list of runs") end' <<<"$runs") || return 0
  read -ra ids <<<"$list"
  if ((${#ids[@]} > 5)); then
    note "more than five pull request runs are listed; only five are read"
    ids=("${ids[@]:0:5}")
    unread=1
  fi
  for id in "${ids[@]}"; do
    dir=$work/run-$id
    if ! timeout -k 10 120 gh run download "$id" -R "$repository" -n kernel -D "$dir" >&2; then
      note "pull request run $id: cannot download its kernel"
      unread=1
    elif ! other=$(read_description "$dir/kernel.json"); then
      note "pull request run $id: no usable description"
      unread=1
    else
      read -r path hash <<<"$other"
      if [[ "$path" != "$store_path" ]]; then
        note "pull request run $id: built another store path, $path"
        unread=1
      else
        [[ "$hash" == "$nar_hash" ]] || differs "pull request run $id" "$hash"
        equal=1
      fi
    fi
  done
  ((!equal || unread)) || confirmed pull-request
}

check_build() {
  local built hash
  built=$(guix build \
    --substitute-urls="https://bordeaux.guix.gnu.org https://ci.guix.gnu.org" \
    -L "$repo/channel" linux-thinkpad-p14s-gen1-amd) || die "the build failed"
  [[ "$built" == "$store_path" ]] ||
    die "the build printed '$built', not $store_path"
  hash=$(guix hash -S nar "$built") || die "cannot hash $built"
  [[ "$hash" =~ ^[0-9a-df-np-sv-z]{52}$ ]] || die "not a hash: '$hash'"
  [[ "sha256:$hash" == "$nar_hash" ]] || differs "this build" "sha256:$hash"
  confirmed build
}

check_site
note "the site does not confirm $store_path; looking for the pull request's run"
check_pull_request
note "no pull request run confirms it; building"
check_build
