#!/usr/bin/env bats
# scripts/reuse-kernel.sh and its helpers against the real Guix: the key pair,
# the signer, the nar and HTTP ("stored"), the daemon (fetch-item.scm) and the
# local server (serve-directory.scm).
# Needs the system guix and its daemon, offline. The items are tiny and their
# content fixed. Keys are throwaway and /etc/guix is neither read for trust nor
# changed. Fixtures: tests/fixtures/reuse-kernel/ and
# tests/fixtures/substitute-site/ (the logging HTTP server).

# Variables and output from "run" are per test in bats.
# shellcheck disable=SC2030,SC2031,SC2154

bats_require_minimum_version 1.5.0

setup_file() {
  export HOME="$BATS_FILE_TMPDIR/home" XDG_CACHE_HOME="$BATS_FILE_TMPDIR/cache"
  mkdir -p "$HOME" "$XDG_CACHE_HOME"
}

setup() {
  load ../helpers/common
  load ../fixtures/substitute-site/common
  load ../fixtures/substitute-site/integration
  load ../fixtures/reuse-kernel/integration
  common_setup
  rk_int_setup
}

teardown() {
  # Stops the servers and makes the restored trees writable.
  ss_teardown
  common_teardown
}

# exported_item: a small item under the kernel's package name (ITEM), exported
# into STORED as the workflow would keep it.
exported_item() {
  ITEM=$(rk_add_item tree linux-thinkpad-p14s-gen1-amd-0.0.1)
  [[ "$ITEM" == /gnu/store/*-linux-thinkpad-p14s-gen1-amd-0.0.1 ]]
  STORED="$TEST_ROOT/stored-kernel"
  rk_export "$ITEM" "$STORED"
}

# assert_server_gone: nothing answers at the URL the item was fetched from.
assert_server_gone() {
  local url item
  read -r url item <"$RK_REC/fetches"
  run curl --silent --max-time 10 "${url%/}/nix-cache-info"
  [[ "$status" -eq 7 ]] || {
    echo "$url still answers (curl status $status)" >&2
    return 1
  }
}

@test "CI-T215 an exported item offered as a stored kernel is restored identical through the real signer and server" {
  exported_item
  rk_stored "$STORED" "$ITEM"
  ss_assert_ok
  [[ "$output" == source=reused ]]

  local url item
  read -r url item <"$RK_REC/fetches"
  [[ "$url" == http://127.0.0.1:* && "$item" == "$ITEM" ]]
  [[ "$(cat "$RK_REC/key.modes")" == $'600\n600' ]]
  local scm="$REPO_ROOT/tests/fixtures/export-kernel/store.scm"
  guix repl -- "$scm" nar "$ITEM" "$TEST_ROOT/item.nar"
  guix repl -- "$scm" nar "$RK_REC/restored" "$TEST_ROOT/restored.nar"
  cmp "$TEST_ROOT/item.nar" "$TEST_ROOT/restored.nar"
  assert_server_gone
}

@test "CI-T448 a kernel stored under an older Guix pin is restored identical, and the stored files are not changed" {
  exported_item
  jq '.guix_commit = "1" * 40' "$STORED/kernel.json" >"$TEST_ROOT/kernel.json"
  cp "$TEST_ROOT/kernel.json" "$STORED/kernel.json"
  local before
  before=$(tree_checksum "$STORED")

  rk_stored "$STORED" "$ITEM"
  ss_assert_ok
  [[ "$output" == source=reused ]]
  local scm="$REPO_ROOT/tests/fixtures/export-kernel/store.scm"
  guix repl -- "$scm" nar "$ITEM" "$TEST_ROOT/item.nar"
  guix repl -- "$scm" nar "$RK_REC/restored" "$TEST_ROOT/restored.nar"
  cmp "$TEST_ROOT/item.nar" "$TEST_ROOT/restored.nar"
  [[ "$(tree_checksum "$STORED")" == "$before" ]]
}

@test "CI-T216 a stored kernel with a right archive checksum but a false nar hash is not restored" {
  exported_item
  # The export as it is gets reused, so the refusal is about the change.
  rk_stored "$STORED" "$ITEM"
  ss_assert_ok
  [[ "$output" == source=reused ]]
  find "$RK_REC" -type d ! -perm -u+w -exec chmod u+w {} +
  rm -rf "${RK_REC:?}"/restored "$RK_REC/fetches" "$RK_CONF/acl"
  : >"$RK_REC/calls"

  jq '.nar_hash = "sha256:" + ("1" * 52)' "$STORED/kernel.json" >"$TEST_ROOT/kernel.json"
  cp "$TEST_ROOT/kernel.json" "$STORED/kernel.json"
  rk_stored "$STORED" "$ITEM"
  ss_assert_ok
  [[ "$output" == source=compiled ]]
  # The signer is what refused it, so nothing was trusted or fetched.
  [[ "$stderr" == *"does not hold the nar of the description"* ]]
  [[ ! -e "$RK_CONF/acl" && ! -e "$RK_REC/fetches" && ! -e "$RK_REC/restored" ]]
}

# fetch_item URL ITEM: the helper, with the real daemon.
fetch_item() {
  local helper="$REPO_ROOT/scripts/lib/fetch-item.scm"
  [[ -f "$helper" ]] || {
    echo "scripts/lib/fetch-item.scm does not exist" >&2
    return 1
  }
  run --separate-stderr timeout -k 10 300 guix repl -- "$helper" "$1" "$2" </dev/null
  echo "exit status $status: $output $stderr"
}

@test "CI-T217 the daemon asks the given server for only this item, and an absent one fails without a build" {
  local absent hash
  absent=$(rk_absent_path)
  hash=${absent#/gnu/store/}
  hash=${hash%%-*}
  mkdir -p "$TEST_ROOT/site"
  echo 'StoreDir: /gnu/store' >"$TEST_ROOT/site/nix-cache-info"
  ss_serve "$TEST_ROOT/site"

  fetch_item "$SS_SITE_URL" "$absent"
  [[ "$status" -ne 0 && "$status" -ne 124 ]]
  cat "$SS_HTTP_LOG"
  [[ "$(command grep '\.narinfo$' "$SS_HTTP_LOG" | sort -u)" == "/$hash.narinfo" ]]
  [[ ! -e "$absent" ]]
}

@test "CI-T217 an item already in the store is reported as available" {
  local item
  item=$(rk_add_item present reuse-kernel-present-0)
  [[ -e "$item" ]]
  mkdir -p "$TEST_ROOT/site"
  echo 'StoreDir: /gnu/store' >"$TEST_ROOT/site/nix-cache-info"
  ss_serve "$TEST_ROOT/site"

  fetch_item "$SS_SITE_URL" "$item"
  [[ "$status" -eq 0 ]]
}

# serve_directory ROOT: start the helper; sets SERVE_PORT. Teardown stops it.
serve_directory() {
  local helper="$REPO_ROOT/scripts/lib/serve-directory.scm" i pid
  [[ -f "$helper" ]] || {
    echo "scripts/lib/serve-directory.scm does not exist" >&2
    return 1
  }
  guix repl -- "$helper" "$1" "$TEST_ROOT/port" </dev/null \
    >"$TEST_ROOT/server.out" 2>&1 3>&- &
  pid=$!
  SS_SERVERS+=("$pid")
  for ((i = 0; i < 600; i++)); do
    [[ -s "$TEST_ROOT/port" ]] && break
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.1
  done
  [[ -s "$TEST_ROOT/port" ]] || {
    cat "$TEST_ROOT/server.out" >&2
    return 1
  }
  SERVE_PORT=$(cat "$TEST_ROOT/port")
}

# http_status PATH: the status the server answers, the path sent as written.
http_status() {
  curl --silent --path-as-is --max-time 30 --output "$TEST_ROOT/body" \
    --write-out '%{http_code}' "http://127.0.0.1:$SERVE_PORT$1"
}

@test "CI-T218 the local server listens on loopback only and answers 404 to paths with .." {
  local root="$TEST_ROOT/root" path
  mkdir -p "$root/nar"
  echo inside >"$root/nix-cache-info"
  echo "nar inside" >"$root/nar/file"
  echo outside >"$TEST_ROOT/outside"
  serve_directory "$root"

  # It serves what is there.
  [[ "$(http_status /nix-cache-info)" == 200 ]]
  cmp "$root/nix-cache-info" "$TEST_ROOT/body"
  [[ "$(http_status /nar/file)" == 200 ]]
  cmp "$root/nar/file" "$TEST_ROOT/body"
  [[ "$(http_status /absent)" == 404 ]]

  [[ "$(rk_listen_addresses "$SERVE_PORT" /proc/net/tcp /proc/net/tcp6)" == 0100007F ]]

  for path in /../outside /nar/../../outside /nar/../nix-cache-info \
    /%2e%2e/outside /nar/%2e%2e/%2e%2e/outside; do
    echo "path $path"
    [[ "$(http_status "$path")" == 404 ]]
    run command grep -q outside "$TEST_ROOT/body"
    [[ "$status" -ne 0 ]]
  done
}
