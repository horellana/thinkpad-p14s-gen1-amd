#!/usr/bin/env bash
# Prints the page of the substitute site that make-substitute-site.sh built in
# SITE_DIR: site-index.html with the kernels that SITE_DIR/kernels.json lists,
# the facts of their narinfos, the commit of DESCRIPTION (kernel.json of the
# newest one), PUBLIC_KEY and SITE_URL.
# Every value is checked or escaped. The same input gives the same page.
# Needs jq and sed.
set -euo pipefail

die() {
  echo "site-index: $*" >&2
  exit 1
}

[[ $# -eq 4 ]] || die "usage: scripts/lib/site-index.sh SITE_DIR DESCRIPTION PUBLIC_KEY SITE_URL"
site=$1 description=$2 public=$3 site_url=$4
template=$(dirname "${BASH_SOURCE[0]}")/site-index.html
hash_re='[0-9a-df-np-sv-z]{32}'

# escape TEXT: TEXT as HTML. "@" too, so that no value looks like a placeholder.
escape() {
  jq -rn --arg text "$1" '$text | @html | gsub("@"; "&#64;")'
}

# for_sed TEXT: TEXT as the replacement of a sed "s|...|...|" command.
for_sed() {
  printf '%s\n' "$1" | sed -e 's/[\\&|]/\\&/g' -e '$!s/$/\\/'
}

# field NAME FILE: the value of the only NAME line of a narinfo.
field() {
  [[ "$(command grep -c "^$1:" "$2")" -eq 1 ]] && sed -n "s/^$1: //p" "$2"
}

listed=$(jq -ers --arg hash_re "$hash_re" '
  if length == 1 and (.[0]
    | type == "object" and .schema == 1
      and (.kernels | type == "array" and length > 0
           and all(type == "string" and test("\\A" + $hash_re + "\\z"))))
  then .[0].kernels | join(" ")
  else error("unknown index") end' "$site/kernels.json") ||
  die "unknown index: $site/kernels.json"

for file in "$site"/*.narinfo; do
  name=${file##*/}
  [[ " $listed " == *" ${name%.narinfo} "* ]] || die "not listed in kernels.json: $name"
done

rows=''
for hash in $listed; do
  narinfo=$site/$hash.narinfo
  [[ -f "$narinfo" ]] || die "no narinfo: $narinfo"
  path=$(field StorePath "$narinfo") || die "no single StorePath: $narinfo"
  [[ "$path" =~ ^/gnu/store/$hash-linux-thinkpad-p14s-gen1-amd-([0-9]+(\.[0-9]+)*)$ ]] ||
    die "bad StorePath: $narinfo"
  version=${BASH_REMATCH[1]}
  nar_hash=$(field NarHash "$narinfo") || die "no single NarHash: $narinfo"
  [[ "$nar_hash" =~ ^sha256:[0-9a-df-np-sv-z]{52}$ ]] || die "bad NarHash: $narinfo"
  size=$(field FileSize "$narinfo") || die "no single FileSize: $narinfo"
  [[ "$size" =~ ^[0-9]{1,15}$ ]] || die "bad FileSize: $narinfo"
  # In tenths of a MB (1,000,000 bytes), rounded.
  tenths=$(((10#$size + 50000) / 100000))
  rows+="<tr class=\"kernel\">"
  rows+="<td class=\"version\">$(escape "$version")</td>"
  rows+="<td class=\"store-path\">$(escape "$path")</td>"
  rows+="<td class=\"nar-hash\">$(escape "$nar_hash")</td>"
  rows+="<td class=\"size\">$((tenths / 10)).$((tenths % 10)) MB</td>"
  rows+=$'</tr>\n'
done

commit=$(jq -er '.commit | strings | select(test("\\A[0-9a-f]{40}\\z"))' "$description") ||
  die "no commit in the description: $description"
[[ -f "$public" && -r "$public" ]] || die "no public key: $public"

sed -e "s|@ROWS@|$(for_sed "${rows%$'\n'}")|" \
  -e "s|@COMMIT@|$(for_sed "$(escape "$commit")")|" \
  -e "s|@SITE_URL@|$(for_sed "$(escape "$site_url")")|g" \
  -e "s|@PUBLIC_KEY@|$(for_sed "$(escape "$(<"$public")")")|" \
  "$template" || die "cannot fill $template"
