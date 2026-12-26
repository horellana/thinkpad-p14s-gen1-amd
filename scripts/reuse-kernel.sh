#!/usr/bin/env bash
# Gets an already built kernel into the store, so that the build stage does not
# compile it. Results are name=value lines on stdout, the rest goes to stderr.
#   published SITE_URL       asks the substitute site for this commit's kernel
#   stored DIR               offers the kernel kept in DIR by an earlier run
#   report STORE_PATH SOURCE writes where the kernel came from to the summary
# "source=compiled" means nothing was obtained: the build stage will compile.
# Any doubt ends like that, not in a failure.
#
# JOB_STATUS, for report: the job's state so far (default success). Unless it is
# success, a kernel that was not obtained is not reported as compiled.
# SUBSTITUTE_PUBLIC_KEY overrides keys/substitutes.pub.
# SUBSTITUTE_EXPECTED_PATH, for tests only, replaces the store path computed
# from the channel.
# Needs guix and its daemon, jq, sudo and timeout on PATH.
set -euo pipefail

die() {
  echo "reuse-kernel: $*" >&2
  exit 1
}

usage="usage: scripts/reuse-kernel.sh published SITE_URL | stored DIR | report STORE_PATH SOURCE"

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
kernel_re='^/gnu/store/([0-9a-df-np-sv-z]{32})-linux-thinkpad-p14s-gen1-amd-[0-9]+(\.[0-9]+)*$'

# expected_path: the store path of this checkout's kernel.
expected_path() {
  if [[ -n "${SUBSTITUTE_EXPECTED_PATH+set}" ]]; then
    echo "$SUBSTITUTE_EXPECTED_PATH"
  else
    guix repl -L "$repo/channel" -- "$repo/scripts/lib/expected-kernel.scm"
  fi
}

# authorize KEY_FILE: trust substitutes signed by it. sudo's PATH lacks Guix.
authorize() {
  # shellcheck disable=SC2024 # The key is ours to read; only guix needs root.
  sudo "$(command -v guix)" archive --authorize <"$1" >&2
}

# fetch URL ITEM: have the daemon download ITEM from URL only.
fetch() {
  timeout 900 guix repl -- "$repo/scripts/lib/fetch-item.scm" "$1" "$2" >&2
}

published() {
  local item hash source=compiled
  item=$(expected_path) || die "cannot compute the path of this checkout's kernel"
  [[ "$item" =~ $kernel_re ]] || die "not a kernel path: '$item'"
  hash=${BASH_REMATCH[1]}
  if authorize "${SUBSTITUTE_PUBLIC_KEY:-$repo/keys/substitutes.pub}" &&
    fetch "$1" "$item"; then
    source=downloaded
  fi
  printf 'store_path=%s\nstore_hash=%s\nsource=%s\n' "$item" "$hash" "$source"
}

work=''
server=''
cleanup() {
  if [[ -n "$server" ]]; then
    kill "$server" 2>/dev/null || true
    wait "$server" 2>/dev/null || true
  fi
  [[ -z "$work" ]] || rm -rf "$work"
}

# offer DIR: get the kernel stored in DIR into the store, signed with a key made
# for this run and served on loopback: the daemon takes no file:// URL from us.
# It runs as a condition, where set -e does not apply.
offer() {
  local item nar_hash pinned port i
  [[ -f "$1/kernel.nar.zst" && -f "$1/kernel.json" ]] || return 1
  work=$(mktemp -d "${TMPDIR:-/tmp}/reuse-kernel.XXXXXX") || return 1
  mkdir "$work/copy" "$work/key" "$work/empty" || return 1
  cp "$1/kernel.nar.zst" "$work/copy/" || return 1
  # The pin may have moved since the kernel was stored, and the site script only
  # takes the pinned Guix's commit. The path and the archive are checked anyway,
  # and the key dies with this run.
  pinned=$(sed -nE 's/.*\(commit "([0-9a-f]{40})"\).*/\1/p' "$repo/ci/channels.lock") ||
    return 1
  jq --arg commit "$pinned" '.guix_commit = $commit' "$1/kernel.json" \
    >"$work/copy/kernel.json" || return 1
  item=$(expected_path) && [[ "$item" =~ $kernel_re ]] || return 1
  [[ "$(jq -r .store_path "$work/copy/kernel.json")" == "$item" ]] || return 1
  nar_hash=$(jq -er .nar_hash "$work/copy/kernel.json") || return 1

  guix repl -- "$repo/scripts/lib/key-pair.scm" "$work/key" >&2 || return 1
  # This checks the archive against its description. The site has no previous
  # kernels: its "live site" is an empty directory.
  SUBSTITUTE_PUBLIC_KEY=$work/key/key.pub SUBSTITUTE_CONFIRMED_HASH=$nar_hash \
    "$repo/scripts/make-substitute-site.sh" \
    "$work/copy" "$work/key/key.sec" "$work/site" "file://$work/empty" >&2 || return 1
  authorize "$work/key/key.pub" || return 1

  guix repl -- "$repo/scripts/lib/serve-directory.scm" "$work/site" "$work/port" >&2 &
  server=$!
  # At most 30 seconds for it to listen.
  for ((i = 0; i < 300; i++)); do
    [[ ! -s "$work/port" ]] || break
    kill -0 "$server" 2>/dev/null || return 1
    sleep 0.1
  done
  port=$(cat "$work/port") || return 1
  fetch "http://127.0.0.1:$port" "$item"
}

stored() {
  local source=compiled
  trap cleanup EXIT
  if offer "$1"; then
    source=reused
  fi
  echo "source=$source"
}

report() {
  local text line
  case $2 in
    downloaded) text="downloaded from the site" ;;
    reused) text="reused from an earlier run" ;;
    *)
      text=compiled
      [[ "${JOB_STATUS:-success}" == success ]] || text="the build failed"
      ;;
  esac
  line="Kernel \`$1\`: $text"
  if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
    echo "$line" >>"$GITHUB_STEP_SUMMARY"
  else
    echo "$line"
  fi
}

case ${1-} in
  published)
    [[ $# -eq 2 && "$2" =~ ^https?:// ]] || die "$usage"
    published "$2"
    ;;
  stored)
    [[ $# -eq 2 ]] || die "$usage"
    stored "$2"
    ;;
  report)
    [[ $# -eq 3 ]] || die "$usage"
    report "$2" "$3"
    ;;
  *) die "$usage" ;;
esac
