# shellcheck shell=bash
# status and stderr come from bats "run"; the SI_* variables are used by the
# tests.
# shellcheck disable=SC2034,SC2153,SC2154
# Shared by tests/unit/site-index.bats and site-index-hook.bats. Load after
# tests/helpers/common and substitute-site/common.

SI_FIXTURES="$REPO_ROOT/tests/fixtures/site-index"
SI_SCRIPT="$REPO_ROOT/scripts/lib/site-index.sh"
SI_DOC="$REPO_ROOT/docs/substitutes.md"
SI_SITE_URL=https://horellana.github.io/thinkpad-p14s-gen1-amd
SI_REPO_URL=https://github.com/horellana/thinkpad-p14s-gen1-amd
SI_NONGUIX='"https://substitutes.nonguix.org"'
SI_COMMIT=0123456789abcdef0123456789abcdef01234567

# si_setup: call after common_setup.
si_setup() {
  SI_SITE="$TEST_ROOT/site"
  SI_DESCRIPTION="$TEST_ROOT/kernel.json"
  SI_KEY="$TEST_ROOT/key.pub"
  SI_PAGE="$TEST_ROOT/index.html"
  printf '(public-key \n (ecc \n  (curve Ed25519)\n  (q #0123ABCD#)\n  )\n )\n' >"$SI_KEY"
}

# si_nar_hash CHAR: a made-up content hash, CHAR 52 times.
si_nar_hash() {
  local hash
  printf -v hash '%52s' ''
  printf 'sha256:%s\n' "${hash// /$1}"
}

# si_narinfo CHAR VERSION FILE_SIZE: put a narinfo in the site. Its signature is
# not one: the helper does not check signatures.
si_narinfo() {
  mkdir -p "$SI_SITE/nar"
  cat >"$SI_SITE/$(ss_hash "$1").narinfo" <<END
StorePath: $(ss_store_path "$1" "$SS_PACKAGE-$2")
NarHash: $(si_nar_hash "$1")
NarSize: 4096
References:
Signature: 1;stub;0123
URL: nar/0000000000000000000000000000000000000000000000000000000000000000.nar.zst
Compression: zstd
FileSize: $3
END
}

# si_site CHAR:VERSION:FILE_SIZE...: a site listing these kernels, newest first,
# and the description of the first one.
si_site() {
  local spec c version size names=()
  rm -rf "${SI_SITE:?}"
  mkdir -p "$SI_SITE/nar"
  echo 'StoreDir: /gnu/store' >"$SI_SITE/nix-cache-info"
  for spec in "$@"; do
    IFS=: read -r c version size <<<"$spec"
    si_narinfo "$c" "$version" "$size"
    names+=("$(ss_hash "$c")")
  done
  jq -n '{schema: 1, kernels: $ARGS.positional}' --args "${names[@]}" \
    >"$SI_SITE/kernels.json"
  IFS=: read -r c version size <<<"$1"
  jq -n --arg commit "$SI_COMMIT" \
    --arg store_path "$(ss_store_path "$c" "$SS_PACKAGE-$version")" \
    --arg nar_hash "$(si_nar_hash "$c")" \
    '{commit: $commit, guix_commit: ("b" * 40), store_path: $store_path,
      nar_hash: $nar_hash, nar_size: 4096, archive_sha256: ("0" * 64),
      archive_size: 30, references: []}' >"$SI_DESCRIPTION"
}

# si_run [SITE_URL [PUBLIC_KEY]]: run the helper from an empty directory, its
# stdout going to SI_PAGE. Sets status and stderr. Fails the test when the
# helper does not exist.
si_run() {
  if [[ ! -f "$SI_SCRIPT" ]]; then
    echo "scripts/lib/site-index.sh does not exist" >&2
    return 1
  fi
  mkdir -p "$TEST_ROOT/cwd"
  cd "$TEST_ROOT/cwd" || return 1
  # shellcheck disable=SC2016
  run --separate-stderr bash -c 'timeout 60 bash "$@" >"$0"' "$SI_PAGE" \
    "$SI_SCRIPT" "$SI_SITE" "$SI_DESCRIPTION" "${2:-$SI_KEY}" \
    "${1:-$SI_SITE_URL}" </dev/null
}

# si_page [SITE_URL [PUBLIC_KEY]]: run the helper; it must print a page.
si_page() {
  si_run "$@" || return 1
  [[ "$status" -eq 0 && -s "$SI_PAGE" ]] || {
    echo "exit status $status: $stderr" >&2
    return 1
  }
}

# si_markup [PAGE]: check that the page is well-formed and list its elements and
# attributes (see markup.awk).
si_markup() { awk -f "$SI_FIXTURES/markup.awk" "${1:-$SI_PAGE}"; }

# si_json [PAGE]: the page as yq reads it. yq decodes the references and trims
# the ends of each text.
si_json() { yq -p xml --xml-strict-mode -o json "${1:-$SI_PAGE}"; }

# shellcheck disable=SC2016
SI_JQ='
  def text:
    if type == "object" then
      [to_entries[] | select(.key | test("^[+](@|p_|directive)") | not)
       | .value | text] | join(" ")
    elif type == "array" then map(text) | join(" ")
    elif . == null then ""
    else tostring end;
  def one($what):
    if length == 1 then .[0]
    else error("\(length) times instead of once: \($what)") end;
  def by_id($id):
    [.. | objects | select(."+@id"? == $id)] | one("id \($id)");
'

# si_text ID [PAGE]: the text of the only element with that id.
si_text() { si_json "${2:-}" | jq -er --arg id "$1" "$SI_JQ"'by_id($id) | text'; }

# si_all_text [PAGE]: all the text of the page, white space collapsed.
si_all_text() {
  si_json "${1:-}" | jq -er "$SI_JQ"'text | gsub("\\s+"; " ")'
}

# si_rows [PAGE]: one line per kernel row of the table "kernels", in page order:
# version, store path, content hash and size, separated by tabs.
si_rows() {
  si_json "${1:-}" | jq -er "$SI_JQ"'
    by_id("kernels")
    | .. | objects | .tr? // empty | if type == "array" then .[] else . end
    | objects | select(."+@class"? == "kernel")
    | [.td | if type == "array" then .[] else . end] as $cells
    | [("version", "store-path", "nar-hash", "size") as $class
       | [$cells[] | objects | select(."+@class"? == $class)]
       | one("cell \($class)") | text]
    | join("\t")'
}

# si_row CHAR VERSION SIZE_TEXT: the line si_rows prints for that kernel.
si_row() {
  printf '%s\t%s\t%s\t%s\n' "$2" "$(ss_store_path "$1" "$SS_PACKAGE-$2")" \
    "$(si_nar_hash "$1")" "$3"
}

# si_assert_equal GOT EXPECTED
si_assert_equal() {
  [[ "$1" == "$2" ]] || {
    printf 'got:\n%s\nexpected:\n%s\n' "$1" "$2" >&2
    return 1
  }
}

# si_assert_well_formed [PAGE]: the page is XML and no placeholder is left.
si_assert_well_formed() {
  local page=${1:-$SI_PAGE}
  si_markup "$page" >/dev/null || return 1
  si_json "$page" | jq -e 'has("html")' >/dev/null || return 1
  if command grep -nE '@[A-Z][A-Z0-9_]*@' "$page" >&2; then
    echo "a placeholder is left" >&2
    return 1
  fi
}

# si_assert_self_contained [PAGE]: no script, nothing loaded from elsewhere, and
# links only as https:// on <a>.
si_assert_self_contained() {
  local page=${1:-$SI_PAGE} markup
  markup=$(si_markup "$page") || return 1
  awk -F '\t' '
    { element = tolower($2); attribute = tolower($3); value = $4 }
    $1 == "E" && element ~ /^(.*:)?(script|link|img|iframe|object|form|base)$/ {
      print "forbidden element: " $2; bad = 1
    }
    $1 == "A" && (attribute ~ /^on/ || attribute ~ /^(.*:)?src$/ ||
                  (attribute == "style" && tolower(value) ~ /url/)) {
      print "forbidden attribute: " $2 " " $3; bad = 1
    }
    $1 == "A" && attribute ~ /^(.*:)?href$/ &&
        (element != "a" || value !~ /^https:\/\//) {
      print "forbidden link: " $2 " " value; bad = 1
    }
    END { exit bad }' <<<"$markup" >&2 || return 1
  if command grep -niE '@import|url\(' "$page" >&2; then
    echo "the style loads something" >&2
    return 1
  fi
}

# si_servers FILE: the servers, in order, of the (substitute-urls ...) form of
# the Scheme code in FILE, one per line.
si_servers() {
  sed 's/;;.*$//' "$1" | awk '
    { all = all $0 " " }
    END {
      start = index(all, "(substitute-urls")
      if (!start) exit 1
      depth = 0
      for (i = start; i <= length(all); i++) {
        c = substr(all, i, 1)
        if (c == "(") depth++
        else if (c == ")" && --depth == 0) break
      }
      form = substr(all, start, i - start + 1)
      while (match(form, /"https?:\/\/[^"]*"|%default-substitute-urls/)) {
        print substr(form, RSTART, RLENGTH)
        form = substr(form, RSTART + RLENGTH)
      }
    }'
}

# si_key_definition FILE: "NAME FILE_NAME" of the (define NAME (local-file ...))
# of the Scheme code in FILE.
si_key_definition() {
  tr '\n' ' ' <"$1" |
    command grep -oE '\(define +[^ ()]+ +\(local-file +"[^"]+"\) *\)' |
    sed -E 's/^\(define +([^ ()]+) +\(local-file +"([^"]+)"\) *\)$/\1 \2/'
}

# si_assert_no_key RECORD KEY_FILE MARKER: the recorded arguments and
# environment hold neither the key file's path nor its content.
si_assert_no_key() {
  [[ -s "$1" ]] || {
    echo "nothing was recorded" >&2
    return 1
  }
  if command grep -aF -e "$2" -e "$3" "$1" >&2; then
    echo "the helper was given the key file or its content" >&2
    return 1
  fi
}

# si_copy_scripts DIR: a copy of scripts/ and ci/channels.lock in DIR; SS_SCRIPT becomes its
# make-substitute-site.sh. SI_HELPER names the helper to replace.
si_copy_scripts() {
  copy_repo_tree "$1" scripts ci/channels.lock || return 1
  SS_SCRIPT="$1/scripts/make-substitute-site.sh"
  SI_HELPER="$1/scripts/lib/site-index.sh"
  mkdir -p "${SI_HELPER%/*}"
}

# si_stub_helper TAIL: replace the copied helper by one that records its call in
# SI_RECORD and the stub log, then runs TAIL.
si_stub_helper() {
  export SI_RECORD="$TEST_ROOT/helper.record"
  rm -f "${SI_RECORD:?}" "${SI_RECORD:?}.description" "${SI_RECORD:?}.index"
  cat >"$SI_HELPER" <<'END'
#!/usr/bin/env bash
printf 'site-index %s\n' "$*" >>"$STUB_LOG"
{
  printf 'argc %s\n' "$#"
  printf 'arg %s\n' "$@"
  env
} >"$SI_RECORD"
cp "$2" "$SI_RECORD.description"
cp "$1/kernels.json" "$SI_RECORD.index"
END
  printf '%s\n' "$1" >>"$SI_HELPER"
  chmod 755 "$SI_HELPER"
}

# si_live_signed CHAR NAR_HASH: a previous kernel on the live site, validly
# signed, whose NarHash is the given text.
si_live_signed() {
  local archive="$TEST_ROOT/previous.nar.zst" sum description="$TEST_ROOT/previous.json"
  printf 'previous kernel %s\nabcdefghij\n' "$1" >"$archive"
  sum=$(sha256sum "$archive")
  sum=${sum%% *}
  jq -n --arg store_path "$(ss_store_path "$1")" --arg nar_hash "$2" \
    '{store_path: $store_path, nar_hash: $nar_hash, nar_size: 100,
      references: []}' >"$description"
  env -u STUB_LOG "$SS_FIXTURES/bin/guix" repl -- \
    /stub/scripts/lib/substitute-narinfo.scm sign "$SS_KEY" \
    "$SUBSTITUTE_PUBLIC_KEY" "$description" "$archive" "nar/$sum.nar.zst" \
    >"$SS_LIVE/$(ss_hash "$1").narinfo"
  cp "$archive" "$SS_LIVE/nar/$sum.nar.zst"
}
