#!/usr/bin/env bash
# Writes into OUT_DIR (absent or empty) the static substitute site of the kernel
# exported by scripts/export-kernel.sh into ARTIFACT_DIR:
#   nix-cache-info
#   <store hash>.narinfo      signed with the private key in KEY_FILE
#   nar/<sha256>.nar.zst      named after its content
#   kernels.json              the store hashes listed, newest first
#   index.html                the page that explains the site
# Only the kernel this checkout's channel builds to is signed, and only without
# references. The Guix that the description names computes that path: it has to
# be the one of ci/channels.lock or SUBSTITUTE_GUIX_COMMIT.
# A deployment replaces the whole site, so up to four previous kernels of the
# live site SITE_URL are copied unchanged. The pinned Guix's path stays; of the
# others the lowest versions leave first. The live site is untrusted: what does
# not check out is dropped with a warning. A download is tried three times; a
# site that cannot be read then stops the script, and only what it says it does
# not have is missing.
# On failure OUT_DIR is not written.
#
# SUBSTITUTE_CONFIRMED_HASH (required) is the nar hash that a second build
# confirmed (scripts/confirm-kernel.sh); another one is never signed.
# SUBSTITUTE_GUIX_COMMIT (optional) is the newer Guix that the kernel may have
# been built with (scripts/newest-guix.sh).
# SUBSTITUTE_PUBLIC_KEY overrides keys/substitutes.pub.
# SUBSTITUTE_EXPECTED_PATH, for tests only, replaces the store path computed
# from the channel.
# Needs guix, jq, curl and sha256sum on PATH, and git for a newer Guix.
set -euo pipefail

die() {
  echo "make-substitute-site: $*" >&2
  exit 1
}

warn() { echo "make-substitute-site: warning: $*" >&2; }

usage="usage: scripts/make-substitute-site.sh ARTIFACT_DIR KEY_FILE OUT_DIR SITE_URL"

[[ $# -eq 4 && -n "$1" && -n "$2" && -n "$3" ]] || die "$usage"
artifact=$1 key=$2 site_url=${4%/}
[[ "$site_url" =~ ^(https|http|file):// ]] || die "not a site URL: '$4'; $usage"
protocol=${BASH_REMATCH[1]}

out=$(readlink -m -- "$3")
if [[ -e "$out" ]]; then
  [[ -d "$out" && -z "$(ls -A "$out")" ]] || die "$out exists and is not an empty directory"
  out_existed=1
else
  out_existed=0
fi

for tool in guix jq curl sha256sum; do
  command -v "$tool" >/dev/null || die "missing tool: $tool"
done

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
public=${SUBSTITUTE_PUBLIC_KEY:-$repo/keys/substitutes.pub}
[[ -f "$public" && -r "$public" ]] || die "no public key: $public"
[[ -f "$key" && -s "$key" ]] || die "the key file is missing or empty: $key"
mode=$(stat -Lc %a "$key")
(((8#$mode & 8#077) == 0)) || die "the key file is accessible to others (mode $mode): $key"

# The only package this key signs.
hash_re='[0-9a-df-np-sv-z]{32}'
kernel_re="^/gnu/store/($hash_re)-linux-thinkpad-p14s-gen1-amd-[0-9]+(\.[0-9]+)*\$"

work=''
filling=0
cleanup() {
  if ((filling)); then
    rm -rf "${out:?}"/{nar,nix-cache-info,kernels.json,index.html,*.narinfo}
    ((out_existed)) || rmdir "$out" || true
  fi
  [[ -z "$work" ]] || rm -rf "$work"
}
trap cleanup EXIT
work=$(mktemp -d "${TMPDIR:-/tmp}/substitute-site.XXXXXX")
site=$work/site
mkdir -p "$site/nar"

# narinfo_helper ARGS...: what needs Guix's modules.
narinfo_helper() {
  guix repl -- "$repo/scripts/lib/substitute-narinfo.scm" "$@"
}

# The description and the archive, checked before the key is used. It is the
# copies that are checked and signed.
description=$work/kernel.json
[[ -f "$artifact/kernel.json" ]] || die "no description: $artifact/kernel.json"
cp "$artifact/kernel.json" "$description"
jq -es --arg hash_re "$hash_re" '
  def matches($re): type == "string" and test("\\A(?:" + $re + ")\\z");
  def count: type == "number" and . > 0 and . == floor and . < 1e12;
  def item: matches("/gnu/store/" + $hash_re + "-[0-9a-zA-Z+._?=-]+");
  length == 1 and (.[0]
    | type == "object"
      and (.commit | matches("[0-9a-f]{40}"))
      and (.guix_commit | matches("[0-9a-f]{40}"))
      and (.store_path | item)
      and (.nar_hash | matches("sha256:[0-9a-df-np-sv-z]{52}"))
      and (.nar_size | count)
      and (.archive_sha256 | matches("[0-9a-f]{64}"))
      and (.archive_size | count)
      and (.references | type == "array" and all(item)))' \
  "$description" >/dev/null || die "invalid description: $artifact/kernel.json"
confirmed=${SUBSTITUTE_CONFIRMED_HASH-}
[[ "$confirmed" =~ ^sha256:[0-9a-df-np-sv-z]{52}$ ]] ||
  die "SUBSTITUTE_CONFIRMED_HASH is not a nar hash: '$confirmed'"
nar_hash=$(jq -r .nar_hash "$description")
[[ "$nar_hash" == "$confirmed" ]] ||
  die "the description's hash is $nar_hash, but the confirmed one is $confirmed"

store_path=$(jq -r .store_path "$description")
[[ "$store_path" =~ $kernel_re ]] || die "not the kernel package: $store_path"
new_hash=${BASH_REMATCH[1]}
pinned=$(sed -nE 's/.*\(commit "([0-9a-f]{40})"\).*/\1/p' "$repo/ci/channels.lock")
guix_commit=$(jq -r .guix_commit "$description")
[[ "$guix_commit" == "$pinned" || "$guix_commit" == "${SUBSTITUTE_GUIX_COMMIT-}" ]] ||
  die "built with Guix $guix_commit, which is neither the pinned one nor SUBSTITUTE_GUIX_COMMIT"

# computed_path GUIX: the store path of this checkout's kernel with that guix.
computed_path() {
  "$1" repl -L "$repo/channel" -- "$repo/scripts/lib/expected-kernel.scm"
}

# The name alone would let a bad build job have any "kernel" signed, so the
# path must be the one this commit yields.
pinned_hash=''
if [[ -n "${SUBSTITUTE_EXPECTED_PATH+set}" ]]; then
  expected=$SUBSTITUTE_EXPECTED_PATH
else
  guix_used=guix
  if [[ "$guix_commit" != "$pinned" ]]; then
    "$repo/scripts/newest-guix.sh" "$work/guix" "$guix_commit" >/dev/null ||
      die "cannot set up Guix $guix_commit"
    guix_used=$work/guix/bin/guix
    pinned_path=$(computed_path guix) ||
      die "cannot compute the path of the pinned Guix's kernel"
    [[ "$pinned_path" =~ $kernel_re ]] || die "not a kernel path: '$pinned_path'"
    pinned_hash=${BASH_REMATCH[1]}
  fi
  expected=$(computed_path "$guix_used") ||
    die "cannot compute the path of this checkout's kernel"
fi
[[ "$expected" =~ $kernel_re ]] || die "not a kernel path: '$expected'"
[[ "$store_path" == "$expected" ]] ||
  die "the description names $store_path, but this checkout builds $expected"
jq -e '.references == []' "$description" >/dev/null ||
  die "the kernel must not have references: $artifact/kernel.json"
archive_sha256=$(jq -r .archive_sha256 "$description")
archive_size=$(jq -r .archive_size "$description")

archive=$site/nar/$archive_sha256.nar.zst
[[ -f "$artifact/kernel.nar.zst" ]] || die "no archive: $artifact/kernel.nar.zst"
[[ "$(stat -Lc %s "$artifact/kernel.nar.zst")" == "$archive_size" ]] ||
  die "the archive's size is not the description's"
cp "$artifact/kernel.nar.zst" "$archive"
sum=$(sha256sum "$archive")
[[ "${sum%% *}" == "$archive_sha256" ]] || die "the archive's hash is not the description's"

# fetch PATH FILE MAX_BYTES SECONDS: download PATH of the live site, in up to
# three attempts of at most SECONDS each. Fails when the site does not have it
# (404, or no such file). Anything else that goes wrong three times ends the
# script: publishing would drop what could not be read.
# All downloads together have ten minutes: the publish job has thirty.
deadline=''
fetch() {
  local code status attempt left
  [[ -n "$deadline" ]] || deadline=$((SECONDS + 600))
  for attempt in 1 2 3; do
    left=$((deadline - SECONDS))
    ((left > 0)) || die "cannot read $site_url/$1: no time left for downloads"
    ((left < $4)) || left=$4
    status=0
    code=$(curl --silent --show-error --fail --globoff --proto "=$protocol" \
      --connect-timeout 20 --max-time "$left" --max-filesize "$3" \
      --write-out '%{http_code}' --output "$2" "$site_url/$1") || status=$?
    # For curl, 37 is a missing file and 22 an HTTP error.
    case $protocol:$status:$code in
      file:37:* | http*:22:404)
        rm -f "$2"
        return 1
        ;;
      file:0:* | http*:0:200) [[ "$(stat -c %s "$2")" -gt "$3" ]] || return 0 ;;
    esac
    rm -f "$2"
    ((attempt == 3)) || sleep $((3 + RANDOM % 5))
  done
  die "cannot read $site_url/$1 (curl status $status, HTTP $code)"
}

# field NAME FILE: the value of the only NAME line of a narinfo.
field() {
  [[ "$(command grep -c "^$1:" "$2")" -eq 1 ]] && sed -n "s/^$1: //p" "$2"
}

# get_previous HASH: download that kernel of the live site and check it.
declare -A versions
get_previous() {
  local hash=$1 narinfo=$work/previous/$1.narinfo download=$work/previous/$1.nar.zst
  local path url size name sum content
  fetch "$hash.narinfo" "$narinfo" 65536 60 || return 1
  narinfo_helper verify "$public" "$narinfo" || return 1
  path=$(field StorePath "$narinfo") || return 1
  [[ "$path" =~ $kernel_re && "${BASH_REMATCH[1]}" == "$hash" ]] || return 1
  url=$(field URL "$narinfo") || return 1
  [[ "$url" =~ ^nar/([0-9a-f]{64})\.nar\.zst$ ]] || return 1
  name=${BASH_REMATCH[1]}
  size=$(field FileSize "$narinfo") || return 1
  # The signature does not cover lines after it, and the page shows this one.
  content=$(field NarHash "$narinfo") || return 1
  [[ "$content" =~ ^sha256:[0-9a-df-np-sv-z]{52}$ ]] || return 1
  # The kernel is about 30 MB; the bound only limits what the site can make us
  # download.
  fetch "$url" "$download" 268435456 120 || return 1
  [[ "$(stat -c %s "$download")" == "$size" ]] || return 1
  sum=$(sha256sum "$download") || return 1
  [[ "${sum%% *}" == "$name" ]] || return 1
  versions[$hash]=${path##*-}
}

mkdir "$work/previous"
index=$work/index.json
previous=''
# We write at most five entries, so no more are read.
if ! fetch kernels.json "$index" 65536 60; then
  warn "there is no $site_url/kernels.json; publishing only the new kernel"
else
  previous=$(jq -ers --arg hash_re "$hash_re" '
    if length == 1 and (.[0]
      | type == "object" and .schema == 1
        and (.kernels | type == "array"
             and all(type == "string" and test("\\A" + $hash_re + "\\z"))))
    then .[0].kernels[:5] | join(" ")
    else error("unknown index") end' "$index") ||
    die "unknown index at $site_url/kernels.json"
fi
found=()
for hash in $previous; do
  [[ " $new_hash ${found[*]} " != *" $hash "* ]] || continue
  if get_previous "$hash"; then
    found+=("$hash")
  else
    warn "dropping the previous kernel $hash"
  fi
done

# Four stay besides the new one: the pinned Guix's, then those of the highest
# versions, within one the last published, which the live index lists first.
staying=()
[[ -z "$pinned_hash" || " ${found[*]} " != *" $pinned_hash "* ]] ||
  staying=("$pinned_hash")
ranked=$(for hash in "${found[@]}"; do echo "${versions[$hash]} $hash"; done |
  sort -s -k1,1Vr | cut -d' ' -f2)
for hash in $ranked; do
  [[ "$hash" == "$pinned_hash" ]] || ((${#staying[@]} >= 4)) || staying+=("$hash")
done

# Signed only now, when nothing about the live site can stop the script.
narinfo_helper sign "$key" "$public" "$description" "$archive" \
  "nar/$archive_sha256.nar.zst" >"$site/$new_hash.narinfo" ||
  die "cannot sign $store_path"

# The index keeps the order of the live one.
kernels=("$new_hash")
for hash in "${found[@]}"; do
  [[ " ${staying[*]} " == *" $hash "* ]] || continue
  url=$(field URL "$work/previous/$hash.narinfo")
  mv "$work/previous/$hash.nar.zst" "$site/$url"
  mv "$work/previous/$hash.narinfo" "$site/$hash.narinfo"
  kernels+=("$hash")
done

echo 'StoreDir: /gnu/store' >"$site/nix-cache-info"
jq -n '{schema: 1, kernels: $ARGS.positional}' --args "${kernels[@]}" >"$site/kernels.json"
"$repo/scripts/lib/site-index.sh" "$site" "$description" "$public" "$site_url" \
  >"$site/index.html" || die "cannot write the page"

filling=1
mkdir -p "$out"
cp -R "$site/." "$out/"
# Pages needs readable files, whatever the umask.
find "$out" -type d -exec chmod 755 {} +
find "$out" -type f -exec chmod 644 {} +
filling=0
