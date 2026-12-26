#!/usr/bin/env bats
# What only holds once the changes to the kernel's publication work together,
# with the real guix: reuse-kernel.sh with the real site script, and a kernel
# that is published, confirmed from the site and published again.
# Needs the system guix and its daemon, offline. The items are tiny and their
# content fixed. Keys are throwaway, servers listen on 127.0.0.1 and nothing
# under /etc/guix is changed. Fixtures: those of substitute-site, reuse-kernel
# and confirm-kernel.

# Variables and output from "run" are per test in bats.
# shellcheck disable=SC2030,SC2031,SC2034,SC2154

bats_require_minimum_version 1.5.0

setup_file() {
  load ../helpers/common
  load ../fixtures/substitute-site/common
  load ../fixtures/substitute-site/integration
  export SS_KEYS="$BATS_FILE_TMPDIR/keys"
  export HOME="$BATS_FILE_TMPDIR/home" XDG_CACHE_HOME="$BATS_FILE_TMPDIR/cache"
  mkdir -p "$HOME" "$XDG_CACHE_HOME"
  ss_keys "$SS_KEYS/one"
}

setup() {
  load ../helpers/common
  load ../fixtures/substitute-site/common
  load ../fixtures/substitute-site/integration
  load ../fixtures/reuse-kernel/integration
  load ../fixtures/confirm-kernel/common
  common_setup
  ss_setup
  unset SUBSTITUTE_CONFIRMED_HASH SS_CONFIRMED
}

teardown() {
  # Stops the servers and makes the restored trees writable.
  ss_teardown
  common_teardown
}

# exported_item NAME: add a small item under the kernel's package name (ITEM)
# and export it into ARTIFACT with the real script.
exported_item() {
  ITEM=$(rk_add_item "$1" linux-thinkpad-p14s-gen1-amd-0.0.1)
  [[ "$ITEM" == /gnu/store/*-linux-thinkpad-p14s-gen1-amd-0.0.1 ]]
  ARTIFACT="$TEST_ROOT/artifact"
  rk_export "$ITEM" "$ARTIFACT"
}

# site_script DESCRIPTION_DIR KEY OUT_DIR SITE_URL: the real site script. The
# items are exported with the system's Guix, which need not be the pinned one.
site_script() {
  local -x SUBSTITUTE_GUIX_COMMIT
  SUBSTITUTE_GUIX_COMMIT=$(jq -r .guix_commit "$1/kernel.json")
  ss_run_script "$@"
}

# publish DESCRIPTION_DIR OUT_DIR: the real site script with key "one", the live
# site being SS_SITE_URL. SS_CONFIRMED is the confirmed hash.
publish() {
  site_script "$1" "$TEST_ROOT/keys/one/key.sec" "$2" "$SS_SITE_URL"
}

# published_item: export an item, publish it into FIRST and serve a copy of that
# site at SS_SITE_URL, the URL it was published for. Sets ITEM, ARTIFACT, HASH
# (nar hash), COMMIT, STORE_HASH and FIRST; prepares what confirm-kernel.sh
# needs, with a gh stub and a guix that never builds.
published_item() {
  exported_item publication
  HASH=$(jq -r .nar_hash "$ARTIFACT/kernel.json")
  COMMIT=$(jq -r .commit "$ARTIFACT/kernel.json")
  STORE_HASH=${ITEM#/gnu/store/}
  STORE_HASH=${STORE_HASH%%-*}

  local live="$TEST_ROOT/live"
  FIRST="$TEST_ROOT/first"
  mkdir -p "$live"
  ss_serve "$live"
  SS_CONFIRMED=$HASH publish "$ARTIFACT" "$FIRST"
  ss_assert_ok
  cp -R "$FIRST/." "$live/"
  : >"$SS_HTTP_LOG"

  ck_env
  CK_COMMIT=$COMMIT
  CK_REAL_GUIX=$(command -v guix)
  export CK_REAL_GUIX
}

# confirm DESCRIPTION: confirm-kernel.sh against the served site.
confirm() {
  PATH="$CK_FIXTURES/integration-bin:$CK_FIXTURES/bin:$PATH" \
    ck_run "$1" "$COMMIT" "$SS_SITE_URL"
}

# confirmed_output: the nar_hash output of the last confirm, as publish would
# get it: empty when nothing was printed.
confirmed_output() {
  sed -n 's/^nar_hash=//p' "$CK_STDOUT"
}

@test "CI-T235 a kernel stored by an earlier run is still reused now that the site needs a confirmed hash and has a page" {
  # The record directory and wrappers of the reuse fixtures.
  rk_int_setup
  exported_item chain

  # The site script that reuse runs does need the hash and does write the page.
  SS_CONFIRMED=none site_script "$ARTIFACT" "$TEST_ROOT/keys/one/key.sec" \
    "$SS_OUT" "file://$TEST_ROOT/empty-site"
  ss_assert_refused "$SS_OUT"
  site_script "$ARTIFACT" "$TEST_ROOT/keys/one/key.sec" \
    "$TEST_ROOT/control" "file://$TEST_ROOT/empty-site"
  ss_assert_ok
  [[ -s "$TEST_ROOT/control/index.html" ]]

  rk_stored "$ARTIFACT" "$ITEM"
  ss_assert_ok
  [[ "$output" == source=reused ]]

  local scm="$REPO_ROOT/tests/fixtures/export-kernel/store.scm"
  guix repl -- "$scm" nar "$ITEM" "$TEST_ROOT/item.nar"
  guix repl -- "$scm" nar "$RK_REC/restored" "$TEST_ROOT/restored.nar"
  cmp "$TEST_ROOT/item.nar" "$TEST_ROOT/restored.nar"
}

@test "CI-T236 a published kernel is confirmed from the site and published again without changing a byte" {
  published_item

  confirm "$ARTIFACT/kernel.json"
  ck_assert_confirmed "$HASH" site
  command grep -qx "/$STORE_HASH.narinfo" "$SS_HTTP_LOG"
  [[ "$(ck_gh_calls)" -eq 0 && "$(ck_builds)" -eq 0 ]]
  local confirmed
  confirmed=$(confirmed_output)
  : >"$SS_HTTP_LOG"

  local second="$TEST_ROOT/second"
  SS_CONFIRMED=$confirmed publish "$ARTIFACT" "$second"
  ss_assert_ok
  # The live site was read, and nothing of it had to be dropped.
  command grep -qx /kernels.json "$SS_HTTP_LOG"
  [[ "$stderr" != *warning* ]]
  # The page is one of the files compared.
  ss_assert_site "$second" "$STORE_HASH"
  diff -r --no-dereference "$FIRST" "$second"
  [[ "$(tree_checksum "$FIRST")" == "$(tree_checksum "$second")" ]]
}

@test "CI-T237 another content under a published store path is neither confirmed nor signed" {
  published_item

  # A second kernel, consistent with itself, under the published store path.
  ss_artifact other b
  ss_edit other ".store_path = \"$ITEM\" | .commit = \"$COMMIT\""
  local other="$TEST_ROOT/other/artifact" other_hash
  other_hash=$(jq -r .nar_hash "$other/kernel.json")
  [[ "$other_hash" != "$HASH" ]]
  # With its own hash confirmed it would be signed, so only that is missing.
  SS_CONFIRMED=$other_hash publish "$other" "$TEST_ROOT/control"
  ss_assert_ok
  # A pull request run that agrees with it does not outweigh the site.
  ck_runs 101
  ck_artifact 101 "$ITEM" "$other_hash"

  confirm "$other/kernel.json"
  ck_assert_nothing_printed 3
  command grep -qx "/$STORE_HASH.narinfo" "$SS_HTTP_LOG"
  [[ "$(ck_gh_calls)" -eq 0 && "$(ck_builds)" -eq 0 ]]

  local confirmed
  confirmed=$(confirmed_output)
  [[ -z "$confirmed" ]]
  SS_CONFIRMED=$confirmed publish "$other" "$SS_OUT"
  ss_assert_refused "$SS_OUT"
}
