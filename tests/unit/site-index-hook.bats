#!/usr/bin/env bats
# What scripts/make-substitute-site.sh does with the page: it calls
# scripts/lib/site-index.sh after signing, without the key, and publishes
# nothing if that fails.
# Fixtures: those of make-substitute-site.bats (stubbed guix, live site over
# file://) and tests/fixtures/site-index/.

# Variables and output from "run" are per test in bats.
# shellcheck disable=SC2030,SC2031,SC2154

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  load ../fixtures/substitute-site/common
  load ../fixtures/substitute-site/unit
  load ../fixtures/site-index/common
  common_setup
  ss_setup
  NEW=$(ss_hash n)
  A=$(ss_hash a)
  B=$(ss_hash b)
}

teardown() {
  common_teardown
}

@test "CI-T310 the page is written after signing by a helper that gets neither the key file nor its content" {
  local signed called
  si_copy_scripts "$TEST_ROOT/tree"
  si_stub_helper 'echo "STUB PAGE"'
  ss_artifact n
  ss_live a
  ss_run
  ss_assert_ok
  [[ -f "$SI_RECORD" ]] || {
    echo "the helper was not run" >&2
    return 1
  }
  si_assert_no_key "$SI_RECORD" "$SS_KEY" "$SS_MARKER"

  # SITE_DIR DESCRIPTION PUBLIC_KEY SITE_URL, once the index is written.
  command grep -qx 'argc 4' "$SI_RECORD"
  si_assert_equal "$(command grep '^arg ' "$SI_RECORD" | sed -n '3,4p')" \
    "arg $SUBSTITUTE_PUBLIC_KEY"$'\n'"arg $SS_URL"
  [[ "$(jq -r .commit "$SI_RECORD.description")" == "$(jq -r .commit "$SS_ART/kernel.json")" ]]
  cmp "$SI_RECORD.index" "$SS_OUT/kernels.json"
  si_assert_equal "$(<"$SS_OUT/index.html")" "STUB PAGE"

  signed=$(command grep -n '^guix .*substitute-narinfo\.scm sign ' "$STUB_LOG")
  called=$(command grep -n '^site-index ' "$STUB_LOG")
  [[ "${signed%%:*}" -lt "${called%%:*}" ]]
}

@test "CI-T310 the key check finds the key file's path or content in what a helper got" {
  local leak
  si_copy_scripts "$TEST_ROOT/tree"
  mkdir -p "$TEST_ROOT/site"
  echo '{}' >"$TEST_ROOT/site/kernels.json"
  for leak in none argument environment content; do
    echo "leak: $leak"
    si_stub_helper ':'
    case $leak in
      none) "$SI_HELPER" "$TEST_ROOT/site" /dev/null p url ;;
      argument) "$SI_HELPER" "$TEST_ROOT/site" /dev/null "$SS_KEY" url ;;
      environment) LEAK="$SS_KEY" "$SI_HELPER" "$TEST_ROOT/site" /dev/null p url ;;
      content) LEAK=$(<"$SS_KEY") "$SI_HELPER" "$TEST_ROOT/site" /dev/null p url ;;
    esac
    run si_assert_no_key "$SI_RECORD" "$SS_KEY" "$SS_MARKER"
    if [[ $leak == none ]]; then
      [[ "$status" -eq 0 ]]
    else
      [[ "$status" -ne 0 ]]
    fi
  done
}

# assert_nothing_published TAIL: with a helper ending in TAIL the script refuses
# and leaves no OUT_DIR.
assert_nothing_published() {
  si_copy_scripts "$TEST_ROOT/tree"
  si_stub_helper "$1"
  ss_artifact n
  ss_live a
  ss_run
  [[ -f "$SI_RECORD" ]] || {
    echo "the helper was not run (status $status): $stderr" >&2
    return 1
  }
  ss_assert_refused "$SS_OUT"
}

@test "CI-T311 a failing page helper publishes nothing" {
  assert_nothing_published 'exit 1'
}

@test "CI-T311 a page helper that fails after partial output publishes nothing" {
  assert_nothing_published 'printf "<!DOCTYPE html>\n<html><body>"; exit 1'
}

@test "CI-T312 every file but the page is byte for byte the same with and without it" {
  local with="$TEST_ROOT/with/out" without="$TEST_ROOT/without/out"
  ss_artifact n
  ss_live a b
  SS_OUT=$with
  ss_run
  ss_assert_ok
  ss_assert_site "$with" "$NEW" "$A" "$B"
  si_copy_scripts "$TEST_ROOT/tree"
  si_stub_helper 'echo "STUB PAGE"'
  SS_OUT=$without
  ss_run
  ss_assert_ok
  ss_assert_site "$without" "$NEW" "$A" "$B"
  # The first page is the real helper's.
  run cmp -s "$with/index.html" "$without/index.html"
  [[ "$status" -eq 1 ]]
  si_assert_well_formed "$with/index.html"
  diff -r -x index.html "$with" "$without"
}

# fresh_live: an empty live site and no previous output.
fresh_live() {
  ss_reset
  rm -rf "${SS_LIVE:?}"
  mkdir -p "$SS_LIVE/nar"
}

# assert_only_listed CHAR...: the run succeeded, the site and the rows of its
# page are those of the new kernel and CHAR..., and no file of the site holds
# the hostile text.
assert_only_listed() {
  local c hashes=("$NEW") paths
  paths=$(ss_store_path n)
  for c in "$@"; do
    hashes+=("$(ss_hash "$c")")
    paths+=$'\n'$(ss_store_path "$c")
  done
  ss_assert_ok
  ss_assert_site "$SS_OUT" "${hashes[@]}"
  si_assert_well_formed "$SS_OUT/index.html"
  si_assert_self_contained "$SS_OUT/index.html"
  si_assert_equal "$(si_rows "$SS_OUT/index.html" | cut -f2)" "$paths"
  run command grep -raF SS-HOSTILE "$SS_OUT"
  echo "$output"
  [[ "$status" -eq 1 ]]
}

# assert_dropped_a: a was dropped with a warning and b kept.
assert_dropped_a() {
  [[ "$stderr" == *warning*"$A"* ]] || {
    echo "no warning about $A (status $status): $stderr" >&2
    return 1
  }
  assert_only_listed b
  ss_assert_kept b
}

@test "CI-T313 a previous kernel with an extra unsigned NarHash line is dropped and none of it is shown" {
  local line
  ss_artifact n
  for line in 'NarHash: <script>alert("SS-HOSTILE")</script>' \
    "NarHash: $(si_nar_hash 3)"; do
    echo "extra line: $line"
    fresh_live
    ss_live a b
    printf '%s\n' "$line" >>"$SS_LIVE/$A.narinfo"
    ss_run
    assert_dropped_a
  done
}

@test "CI-T313 a previous kernel whose signed NarHash is not a hash is dropped and none of it is shown" {
  local hash
  ss_artifact n
  for hash in '<script>SS-HOSTILE</script>' 'sha256:SS-HOSTILE'; do
    echo "NarHash: $hash"
    fresh_live
    si_live_signed a "$hash"
    ss_live_kernel b
    ss_live_index "$A" "$B"
    ss_run
    assert_dropped_a
  done
}

@test "CI-T313 HTML in the live kernels.json never reaches the page" {
  local html='<script>SS-HOSTILE</script>'
  ss_artifact n

  # An extra field is ignored: both previous kernels stay.
  fresh_live
  ss_live a b
  jq --arg html "$html" '.note = $html' "$SS_LIVE/kernels.json" >"$TEST_ROOT/index.json"
  cp "$TEST_ROOT/index.json" "$SS_LIVE/kernels.json"
  ss_run
  assert_only_listed a b

  # An entry that is no hash makes the whole index unusable: nothing is
  # published over the live site.
  fresh_live
  ss_live a b
  ss_live_index "$A" "$html" "$B"
  ss_run
  ss_assert_refused "$SS_OUT"
}
