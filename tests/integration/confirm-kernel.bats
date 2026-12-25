#!/usr/bin/env bats
# scripts/confirm-kernel.sh and the confirmed hash of
# scripts/make-substitute-site.sh with the real guix: signatures, the site over
# HTTP on 127.0.0.1 and nar hashes. Throwaway keys, nothing under /etc/guix.
# gh is a stub and a guard keeps "guix build" from ever building.
# CI-T260 adds two tiny items to the store, so it needs the daemon.
# Fixtures: tests/fixtures/confirm-kernel/ and substitute-site/.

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
  ss_keys "$SS_KEYS/two"
}

setup() {
  load ../helpers/common
  load ../fixtures/substitute-site/common
  load ../fixtures/substitute-site/integration
  load ../fixtures/confirm-kernel/common
  common_setup
  ss_setup
  ck_env
  unset SS_CONFIRMED SUBSTITUTE_CONFIRMED_HASH
  CK_REAL_GUIX=$(command -v guix)
  export CK_REAL_GUIX
  export PATH="$CK_FIXTURES/integration-bin:$CK_FIXTURES/bin:$PATH"
}

teardown() {
  ss_teardown
  common_teardown
}

@test "CI-T258 a description and confirmed hash that agree do not get another nar signed" {
  local confirmed sum artifact="$TEST_ROOT/a/artifact"
  ss_artifact a a
  confirmed=$(jq -r .nar_hash "$artifact/kernel.json")
  # Control: as built, this artifact is signed.
  SS_CONFIRMED=$confirmed ss_publish a "$TEST_ROOT/w/control"
  ss_assert_ok
  mv "$TEST_ROOT/w/control" "$TEST_ROOT/control"

  # Another valid archive under the same description and confirmed hash.
  ss_artifact other b
  cp "$TEST_ROOT/other/artifact/kernel.nar.zst" "$artifact/kernel.nar.zst"
  sum=$(sha256sum "$artifact/kernel.nar.zst")
  ss_edit a ".archive_sha256 = \"${sum%% *}\"
    | .archive_size = $(stat -c %s "$artifact/kernel.nar.zst")
    | .nar_size = $(jq .nar_size "$TEST_ROOT/other/artifact/kernel.json")"
  [[ "$(jq -r .nar_hash "$TEST_ROOT/other/artifact/kernel.json")" != "$confirmed" ]]
  SS_CONFIRMED=$confirmed ss_publish a "$SS_OUT"
  ss_assert_refused "$SS_OUT"
}

# published: a site with artifact "a", made with key "one" and served on
# loopback. Sets DESCRIPTION, HASH and COMMIT.
published() {
  ss_artifact a a
  ss_publish a "$SS_OUT"
  ss_assert_ok
  ss_serve "$SS_OUT"
  DESCRIPTION="$TEST_ROOT/a/artifact/kernel.json"
  HASH=$(jq -r .nar_hash "$DESCRIPTION")
  COMMIT=$(jq -r .commit "$DESCRIPTION")
  CK_COMMIT=$COMMIT
  : >"$STUB_LOG"
}

@test "CI-T259 a narinfo signed with a real key and served over HTTP confirms" {
  published
  ck_run "$DESCRIPTION" "$COMMIT" "$SS_SITE_URL"
  ck_assert_confirmed "$HASH" site
  command grep -qx "/$(ss_hash a).narinfo" "$SS_HTTP_LOG"
  [[ "$(ck_gh_calls)" -eq 0 && "$(ck_builds)" -eq 0 ]]
}

@test "CI-T259 with another public key the served narinfo counts for nothing and the pull request is asked" {
  published
  ck_runs 101
  ck_artifact 101 "$(ss_store_path a)" "$HASH"
  export SUBSTITUTE_PUBLIC_KEY="$TEST_ROOT/keys/two/key.pub"
  ck_run "$DESCRIPTION" "$COMMIT" "$SS_SITE_URL"
  ck_assert_confirmed "$HASH" pull-request
  command grep -qx "/$(ss_hash a).narinfo" "$SS_HTTP_LOG"
  [[ "$(ck_downloads 101)" -eq 1 && "$(ck_builds)" -eq 0 ]]
}

@test "CI-T260 the hash confirm takes of its own build is the one export-kernel.sh describes" {
  local src="$TEST_ROOT/src" item path
  mkdir -p "$src/bin" "$src/lib"
  echo "confirm-kernel test data" >"$src/lib/data"
  printf '#!/bin/sh\necho confirm-kernel test\n' >"$src/bin/run"
  chmod 755 "$src/bin/run"
  ln -s ../lib/data "$src/bin/link"
  # A store item named like the kernel, so that both scripts take it.
  cat >"$TEST_ROOT/add.scm" <<'SCM'
(use-modules (guix store))
(with-store store
  (display (add-to-store store "linux-thinkpad-p14s-gen1-amd-0.0.1" #t "sha256"
                         (cadr (command-line)))))
SCM
  item=$(timeout -k 10 300 guix repl -- "$TEST_ROOT/add.scm" "$src")
  [[ "$item" == /gnu/store/*-linux-thinkpad-p14s-gen1-amd-0.0.1 ]]
  path="$TEST_ROOT/export"
  timeout -k 10 300 bash "$REPO_ROOT/scripts/export-kernel.sh" "$path" "$item"

  CK_COMMIT=$(jq -r .commit "$path/kernel.json")
  export CK_BUILD_OUTPUT=$item
  # An empty site and no run: only the build can confirm.
  ss_serve "$TEST_ROOT/empty-site"
  ck_run "$path/kernel.json" "$CK_COMMIT" "$SS_SITE_URL"
  ck_assert_confirmed "$(jq -r .nar_hash "$path/kernel.json")" build
  [[ "$(ck_builds)" -eq 1 ]]
}
