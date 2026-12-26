#!/usr/bin/env bats
# The whole chain on a tiny store item named like the kernel:
# scripts/export-kernel.sh, then scripts/make-substitute-site.sh with a
# throwaway key, then "guix substitute" from a server on 127.0.0.1. It proves
# that the two scripts agree on kernel.json.
# Needs the system guix and its daemon, offline. The item's content is fixed, so
# reruns add nothing new to the store. Fixtures:
# tests/fixtures/substitute-site/ (keys, server, substituter) and
# tests/fixtures/export-kernel/store.scm (nar of a store item).

# Variables and output from "run" are per test in bats.
# SC2317: ss_store_path is redefined here and called by the fixtures.
# shellcheck disable=SC2030,SC2031,SC2154,SC2317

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
  common_setup
  ss_setup
  EXPORT="$REPO_ROOT/scripts/export-kernel.sh"
  STORE_SCM="$REPO_ROOT/tests/fixtures/export-kernel/store.scm"
  ARTIFACT="$TEST_ROOT/chain/artifact"
  add_item
  # The fixtures make up store paths; here they must name the real item.
  ss_store_path() { printf '%s\n' "$ITEM"; }
  HASH=$(ss_hash -)
}

teardown() {
  # Stops the server and makes the restored trees writable.
  ss_teardown
  common_teardown
}

# add_item: add a tree, kept in TEST_ROOT/chain/tree, to the store under the
# kernel's package name; sets ITEM. Its layout is the one ss_assert_restored
# expects.
add_item() {
  local tree="$TEST_ROOT/chain/tree"
  mkdir -p "$tree/bin" "$tree/lib"
  echo "kernel-substitute-chain image" >"$tree/bzImage"
  echo "kernel-substitute-chain module" >"$tree/lib/module.ko"
  printf '#!/bin/sh\necho kernel-substitute-chain\n' >"$tree/bin/tool"
  chmod 755 "$tree/bin/tool"
  ln -s ../bzImage "$tree/bin/image"
  cat >"$TEST_ROOT/add-item.scm" <<'SCM'
(use-modules (guix store))
(with-store store
  (display (add-to-store store "linux-thinkpad-p14s-gen1-amd-0.0.1"
                         #t "sha256" (cadr (command-line)))))
SCM
  ITEM=$(timeout -k 10 300 guix repl -- "$TEST_ROOT/add-item.scm" "$tree")
  [[ "$ITEM" == /gnu/store/*-linux-thinkpad-p14s-gen1-amd-0.0.1 ]]
}

# export_item: export ITEM into ARTIFACT with the real script.
export_item() {
  if [[ ! -f "$EXPORT" ]]; then
    echo "scripts/export-kernel.sh does not exist" >&2
    return 1
  fi
  run --separate-stderr timeout -k 10 300 bash "$EXPORT" "$ARTIFACT" "$ITEM" </dev/null
  ss_assert_ok
  cat "$ARTIFACT/kernel.json"
  # The description names the system's Guix, which need not be the pinned one:
  # it is the one the site is told to accept besides it.
  SUBSTITUTE_GUIX_COMMIT=$(jq -r .guix_commit "$ARTIFACT/kernel.json")
  export SUBSTITUTE_GUIX_COMMIT
}

@test "CI-T181 an exported kernel, published to the site, is restored identical by Guix" {
  export_item
  ss_publish chain "$SS_OUT"
  ss_assert_ok
  ss_assert_site "$SS_OUT" "$HASH"
  [[ "$(ss_field "$SS_OUT/$HASH.narinfo" StorePath)" == "$ITEM" ]]

  ss_serve "$SS_OUT"
  ss_substitute -
  ss_assert_restored chain
  # And identical to the store item itself, not only to its source tree.
  guix repl -- "$STORE_SCM" nar "$ITEM" "$TEST_ROOT/item.nar"
  guix repl -- "$STORE_SCM" nar "$SS_DEST" "$TEST_ROOT/restored.nar"
  cmp "$TEST_ROOT/item.nar" "$TEST_ROOT/restored.nar"
}

@test "CI-T181 the site refuses the export once a field of its description is changed" {
  export_item
  # The export as it is gets published, so the refusal is about the change.
  ss_publish chain "$TEST_ROOT/control"
  ss_assert_ok

  ss_edit chain '.nar_hash = "sha256:" + ("1" * 52)'
  ss_publish chain "$SS_OUT"
  ss_assert_refused "$SS_OUT"
}
