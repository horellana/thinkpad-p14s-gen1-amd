#!/usr/bin/env bats
# scripts/lib/site-index.sh SITE_DIR DESCRIPTION PUBLIC_KEY SITE_URL prints the
# page of the substitute site on stdout, or exits 1 with a message.
# Fixtures: tests/fixtures/site-index/. The real helper runs; it needs no Guix.
# What make-substitute-site.sh does with it is in site-index-hook.bats.

# Variables and output from "run" are per test in bats.
# shellcheck disable=SC2030,SC2031,SC2154

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  load ../fixtures/substitute-site/common
  load ../fixtures/site-index/common
  common_setup
  si_setup
}

teardown() {
  common_teardown
}

@test "CI-T300 one published kernel gives one row with its version, path, hash and size, and its commit" {
  si_site n:7.3.6:30005800
  si_page
  si_assert_equal "$(si_rows)" "$(si_row n 7.3.6 '30.0 MB')"
  si_assert_equal "$(si_text commit)" "$SI_COMMIT"
}

# assert_listed SPEC...: the page has one row per kernel, in the order of
# kernels.json, and the commit once.
assert_listed() {
  local spec c version expected=''
  si_site "$@"
  si_page
  for spec in "$@"; do
    IFS=: read -r c version _ <<<"$spec"
    expected+=$(si_row "$c" "$version" '30.0 MB')$'\n'
  done
  si_assert_equal "$(si_rows)" "${expected%$'\n'}"
  si_assert_equal "$(si_text commit)" "$SI_COMMIT"
  [[ "$(command grep -oF "$SI_COMMIT" "$SI_PAGE" | wc -l)" -eq 1 ]]
}

@test "CI-T301 three kernels are listed in the order of kernels.json, with one commit" {
  # Neither the hashes nor the versions are in sorted order.
  assert_listed c:7.3.9:30000000 a:7.3.11:30000000 b:7.3.10:30000000
}

@test "CI-T301 five kernels are all listed in the order of kernels.json, with one commit" {
  assert_listed c:7.3.9:30000000 a:7.3.11:30000000 f:7.4:30000000 \
    b:7.3.10:30000000 d:7.3.2:30000000
}

@test "CI-T302 sizes are shown in millions of bytes with one decimal" {
  si_site a:7.3.4:30005800 b:7.3.3:49999 c:7.3.2:50000 d:7.3.1:1
  si_page
  si_assert_equal "$(si_rows | cut -f4)" $'30.0 MB\n0.0 MB\n0.1 MB\n0.0 MB'
}

@test "CI-T303 the page parses as XML and has no placeholder left" {
  si_site n:7.3.6:30005800
  si_page
  si_assert_well_formed
  si_site c:7.3.9:30000000 a:7.3.8:30000000 b:7.3.7:30000000
  si_page
  si_assert_well_formed
}

@test "CI-T303 the XML and placeholder checks reject bad pages" {
  local sample
  local good='<?xml version="1.0"?>
<!DOCTYPE html>
<html lang="en"><!-- c --><body><br/><p a="1" b='\''&amp;'\''>x &lt; &#39;</p></body></html>'
  printf '%s\n' "$good" >"$SI_PAGE"
  si_assert_well_formed
  for sample in '<html><p>a</html>' '<html><br></html>' '<html><x></y></html>' \
    '<html a=1></html>' '<html a="<"></html>' '<html a="1" a="2"></html>' \
    '<html>a & b</html>' '<html>&nbsp;</html>' '<html>a < b</html>' \
    '<html/><html/>' 'text<html/>' '<html/>text' '' \
    '<html>@SITE_URL@</html>'; do
    echo "sample: $sample"
    printf '%s' "$sample" >"$SI_PAGE"
    run si_assert_well_formed
    [[ "$status" -ne 0 ]]
  done
}

@test "CI-T304 a site URL and a key with markup characters are shown as text and add no element" {
  local url plain elements key
  si_site n:7.3.6:30005800
  si_page
  plain=$(si_markup)
  elements=$(command grep '^E' <<<"$plain")

  url='https://example.test/a<b>x</b>?c="d"&e='\''f'\''&amp;lt;=\1|#g/h'
  key="$TEST_ROOT/hostile.pub"
  cat >"$key" <<'END'
(public-key <script>alert("k")</script>
 & &amp; &lt; ' " > < \1 \n | / #
 </pre><img src="x"/>
)
END
  si_page "$url" "$key"
  si_assert_well_formed
  si_assert_equal "$(si_text site-url)" "$url"
  si_assert_equal "$(si_text public-key)" "$(<"$key")"
  si_assert_equal "$(si_markup | command grep '^E')" "$elements"
}

@test "CI-T305 the page has no script, loads nothing from elsewhere and links only over https" {
  si_site c:7.3.9:30000000 a:7.3.8:30000000 b:7.3.7:30000000
  si_page
  si_assert_self_contained
}

@test "CI-T305 the self-contained check rejects each way of running or loading something" {
  local sample
  printf '%s' '<html><head><style>p { color: red; }</style></head><body>' \
    '<p style="margin: 0">src= on= <a href="https://x.test/">l</a></p></body></html>' \
    >"$SI_PAGE"
  si_assert_self_contained
  for sample in '<script>a</script>' '<SCRIPT/>' '<link rel="x"/>' '<img alt=""/>' \
    '<iframe/>' '<object/>' '<form/>' '<base/>' '<p onclick="a">x</p>' \
    '<p onLoad="a">x</p>' '<video src="https://x.test/v"/>' \
    '<p style="background: url(https://x.test/i)">x</p>' \
    '<p style="URL">x</p>' '<style>@import "https://x.test/s";</style>' \
    '<style>p { background: URL(a); }</style>' '<a href="http://x.test/">l</a>' \
    '<a href="//x.test/">l</a>' '<a href="javascript:a()">l</a>' \
    '<a href="page.html">l</a>' '<area href="https://x.test/"/>'; do
    echo "sample: $sample"
    printf '<html><body>%s</body></html>' "$sample" >"$SI_PAGE"
    run si_assert_self_contained
    [[ "$status" -ne 0 ]]
  done
}

# assert_helper_refuses: the helper exits 1 with a message.
assert_helper_refuses() {
  si_run
  [[ "$status" -eq 1 && -n "$stderr" ]] || {
    echo "exit status $status: $stderr" >&2
    cat "$SI_PAGE" >&2
    return 1
  }
}

# break_and_refuse NAME SED_SCRIPT...: on a good site of two kernels, edit the
# narinfo of the older one.
break_and_refuse() {
  local script
  echo "sample: $1"
  shift
  si_site a:7.3.8:30000000 b:7.3.7:30000000
  for script in "$@"; do
    sed -i "$script" "$SI_SITE/$(ss_hash b).narinfo"
  done
  assert_helper_refuses
}

@test "CI-T306 a narinfo with HTML in a shown field stops the helper" {
  local padding=0000000000000000000000000000000000000000000
  si_site a:7.3.8:30000000 b:7.3.7:30000000
  si_page
  break_and_refuse "HTML after the version" 's|^StorePath: .*|&<script>|'
  break_and_refuse "HTML for a store path" 's|^StorePath: .*|StorePath: <b>x</b>|'
  break_and_refuse "HTML for a hash" 's|^NarHash: .*|NarHash: <script>x</script>|'
  break_and_refuse "HTML of the length of a hash" \
    "s|^NarHash: .*|NarHash: sha256:<script>x$padding|"
  break_and_refuse "HTML for a size" 's|^FileSize: .*|FileSize: <script>|'
  break_and_refuse "HTML after a size" 's|^FileSize: .*|&<b>|'
}

@test "CI-T306 a narinfo with two lines of a shown field stops the helper" {
  si_site a:7.3.8:30000000 b:7.3.7:30000000
  si_page
  break_and_refuse "two StorePath lines" \
    "\$a StorePath: $(ss_store_path b "$SS_PACKAGE-7.3.7")"
  break_and_refuse "two NarHash lines" "\$a NarHash: $(si_nar_hash c)"
  # shellcheck disable=SC2016
  break_and_refuse "two FileSize lines" '$a FileSize: 1'
}

@test "CI-T306 a narinfo that kernels.json does not list stops the helper" {
  si_site a:7.3.8:30000000 b:7.3.7:30000000
  si_page
  si_narinfo c 7.3.6 30000000
  assert_helper_refuses
}

@test "CI-T306 a listed kernel without a narinfo stops the helper" {
  local hash
  hash=$(ss_hash b)
  si_site a:7.3.8:30000000 b:7.3.7:30000000
  si_page
  rm "${SI_SITE:?}/${hash:?}.narinfo"
  assert_helper_refuses
}

@test "CI-T307 the page warns about both risks before it shows the key" {
  local warning at_warning at_key
  si_site n:7.3.6:30005800
  si_page
  warning=$(si_text warning | tr -s '[:space:]' ' ')
  warning=${warning,,}
  echo "warning: $warning"
  [[ "$warning" =~ any\ (package|store\ item) ]]
  [[ "$warning" =~ (laptop|model) && "$warning" == *boot* ]]
  at_warning=$(command grep -boE "id=[\"']warning[\"']" "$SI_PAGE")
  at_key=$(command grep -boE "id=[\"']public-key[\"']" "$SI_PAGE")
  [[ "${at_warning%%:*}" -lt "${at_key%%:*}" ]]
}

@test "CI-T307 the page names the laptop, links the repository and its documentation, and shows the dry run" {
  local text links
  si_site n:7.3.6:30005800
  si_page
  text=$(si_all_text)
  [[ "$text" == *"ThinkPad P14s Gen 1"* && "$text" == *AMD* ]]
  links=$(si_markup | awk -F '\t' '$1 == "A" && $2 == "a" && $3 == "href" { print $4 }')
  echo "$links"
  command grep -qxE "$SI_REPO_URL/?" <<<"$links"
  command grep -qxE "$SI_REPO_URL/blob/master/docs/substitutes\.md(#.*)?" <<<"$links"
  si_assert_equal "$(si_text dry-run)" "guix build -n $SS_PACKAGE"
}

@test "CI-T308 the page and docs/substitutes.md name the same URL, key file, variable and server order" {
  local config="$TEST_ROOT/configuration.scm" documented shown definition
  si_site n:7.3.6:30005800
  si_page "$SI_SITE_URL"
  si_text guix-configuration >"$config"
  cat "$config"

  documented=$(si_servers "$SI_DOC")
  command grep -qxF "$SI_NONGUIX" <<<"$documented"
  documented=$(command grep -vxF "$SI_NONGUIX" <<<"$documented")
  shown=$(si_servers "$config")
  si_assert_equal "$shown" "$documented"
  si_assert_equal "$shown" $'%default-substitute-urls\n"'"$SI_SITE_URL"'"'
  si_assert_equal "$(si_text site-url)" "$SI_SITE_URL"

  definition=$(si_key_definition "$SI_DOC")
  si_assert_equal "$definition" "thinkpad-kernel-key thinkpad-substitutes.pub"
  si_assert_equal "$(si_key_definition "$config")" "$definition"
  # Defined and then authorized.
  command grep -q '(authorized-keys' "$config"
  [[ "$(command grep -oF thinkpad-kernel-key "$config" | wc -l)" -ge 2 ]]
  run command grep -i nonguix "$SI_PAGE"
  [[ "$status" -eq 1 ]]
}

@test "CI-T308 the reading of servers and key definition notices another order or name" {
  local sample="$TEST_ROOT/sample.scm"
  cat >"$sample" <<'END'
(define other-key (local-file "other.pub"))
(substitute-urls
 (append (list "https://a.test") ;; (list "https://comment.test")
         %default-substitute-urls))
(authorized-keys (list "https://not-a-server.test"))
END
  si_assert_equal "$(si_servers "$sample")" $'"https://a.test"\n%default-substitute-urls'
  si_assert_equal "$(si_key_definition "$sample")" "other-key other.pub"
  # The document as it is today.
  si_assert_equal "$(si_servers "$SI_DOC")" \
    "$SI_NONGUIX"$'\n%default-substitute-urls\n"'"$SI_SITE_URL"'"'
}

@test "CI-T309 given keys/substitutes.pub the page shows that key" {
  si_site n:7.3.6:30005800
  si_page "$SI_SITE_URL" "$REPO_ROOT/keys/substitutes.pub"
  si_assert_equal "$(si_text public-key)" "$(<"$REPO_ROOT/keys/substitutes.pub")"
}

@test "CI-T314 the same input gives the same bytes at another time, place and time zone" {
  local first="$TEST_ROOT/first.html"
  si_site c:7.3.9:30000000 a:7.3.8:30000000
  TZ=XXX-14 si_page
  cp "$SI_PAGE" "$first"
  sleep 1.1
  cp -R "$SI_SITE" "$TEST_ROOT/other-site"
  SI_SITE="$TEST_ROOT/other-site"
  find "${SI_SITE:?}" -exec touch -d '2001-02-03 04:05:06' {} +
  # 26 hours behind the first run: another day.
  TZ=XXX+12 si_page
  cmp "$first" "$SI_PAGE"
}

@test "CI-T315 the helper is executable and passes shellcheck" {
  [[ -x "$SI_SCRIPT" ]]
  cd "$REPO_ROOT"
  run shellcheck -x scripts/lib/site-index.sh
  echo "$output"
  [[ "$status" -eq 0 ]]
}
