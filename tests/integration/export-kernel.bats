#!/usr/bin/env bats
# scripts/export-kernel.sh with the real guix and daemon, offline, on tiny items
# added to the store (their content is fixed, so reruns add nothing new).
# Guix itself is the judge: the archive is decompressed, compared with Guix's
# own nar of the item, and restored.

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  common_setup
  SCRIPT="$REPO_ROOT/scripts/export-kernel.sh"
  STORE_SCM="$REPO_ROOT/tests/fixtures/export-kernel/store.scm"
  OUT="$TEST_ROOT/out"
}

teardown() {
  # Guix restores directories read-only; bats could not delete them.
  chmod -R u+w "$TEST_ROOT"
  common_teardown
}

store_op() { timeout -k 10 300 guix repl -- "$STORE_SCM" "$@"; }

# export_item ITEM: export it into OUT and show what happened.
export_item() {
  if [[ ! -f "$SCRIPT" ]]; then
    echo "scripts/export-kernel.sh does not exist" >&2
    return 1
  fi
  run --separate-stderr timeout -k 10 300 bash "$SCRIPT" "$OUT" "$1" </dev/null
  echo "exit status: $status"
  echo "stdout: $output"
  echo "stderr: $stderr"
  [[ "$status" -eq 0 ]]
}

@test "CI-T130 an exported item restores from the archive to an identical tree" {
  local src="$TEST_ROOT/src" item nar_hash sum
  mkdir -p "$src/bin" "$src/lib"
  echo "export-kernel test data" >"$src/lib/data"
  printf '#!/bin/sh\necho export-kernel test\n' >"$src/bin/run"
  chmod 755 "$src/bin/run"
  ln -s ../lib/data "$src/bin/link"
  item=$(store_op add-tree "$src")
  [[ "$item" == /gnu/store/*-export-kernel-test-tree ]]

  export_item "$item"
  [[ "$(find "$OUT" -mindepth 1 -printf '%P %y\n' | sort)" == $'kernel.json f\nkernel.nar.zst f' ]]
  cat "$OUT/kernel.json"

  # zstd frame magic.
  [[ "$(head -c 4 "$OUT/kernel.nar.zst" | od -An -tx1 | tr -d ' \n')" == 28b52ffd ]]
  store_op unzstd "$OUT/kernel.nar.zst" "$TEST_ROOT/exported.nar"
  store_op nar "$item" "$TEST_ROOT/expected.nar"
  cmp "$TEST_ROOT/expected.nar" "$TEST_ROOT/exported.nar"

  store_op restore "$TEST_ROOT/exported.nar" "$TEST_ROOT/restored"
  diff -r --no-dereference "$item" "$TEST_ROOT/restored"
  [[ -x "$TEST_ROOT/restored/bin/run" && ! -x "$TEST_ROOT/restored/lib/data" ]]
  [[ "$(readlink "$TEST_ROOT/restored/bin/link")" == ../lib/data ]]

  nar_hash=$(guix hash -S nar "$item")
  [[ "$(guix hash -S nar "$TEST_ROOT/restored")" == "$nar_hash" ]]
  sum=$(sha256sum "$OUT/kernel.nar.zst")
  jq -e --arg item "$item" --arg nar_hash "sha256:$nar_hash" \
    --argjson nar_size "$(stat -c %s "$TEST_ROOT/expected.nar")" \
    --arg sum "${sum%% *}" --argjson size "$(stat -c %s "$OUT/kernel.nar.zst")" '
    .store_path == $item and .nar_hash == $nar_hash and .nar_size == $nar_size
    and .references == [] and .archive_sha256 == $sum and .archive_size == $size' \
    "$OUT/kernel.json"
}

@test "CI-T131 an item that refers to another lists that path in references" {
  local -a paths
  store_op add-referring >"$TEST_ROOT/paths"
  mapfile -t paths <"$TEST_ROOT/paths"
  [[ ${#paths[@]} -eq 2 && -e "${paths[0]}" && -e "${paths[1]}" ]]

  export_item "${paths[1]}"
  cat "$OUT/kernel.json"
  jq -e --arg item "${paths[1]}" --arg dep "${paths[0]}" \
    '.store_path == $item and .references == [$dep]' "$OUT/kernel.json"
}
