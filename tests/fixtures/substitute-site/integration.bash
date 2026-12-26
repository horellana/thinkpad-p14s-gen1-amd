# shellcheck shell=bash
# The SS_* variables are used by the tests.
# shellcheck disable=SC2034
# Fixtures for tests/integration/substitute-site.bats. Load after
# tests/helpers/common and common.bash. Keys are throwaway, the ACL is private
# and the substituter only ever talks to a server on 127.0.0.1: nothing under
# /etc/guix is read or changed, and neither the daemon nor the store is used.

# ss_keys DIR: a fresh key pair and ACL in DIR.
ss_keys() {
  mkdir -p "$1"
  guix repl -- "$SS_FIXTURES/keygen.scm" "$1"
}

# ss_setup: call after common_setup, with SS_KEYS naming the directory that
# holds the key pairs "one" and "two".
ss_setup() {
  SS_OUT="$TEST_ROOT/w/out"
  SS_SERVERS=()
  SS_CALLS=0
  unset SS_EXPECTED
  mkdir -p "$TEST_ROOT/w" "$TEST_ROOT/empty-site"
  cp -R "$SS_KEYS" "$TEST_ROOT/keys"
  export SUBSTITUTE_PUBLIC_KEY="$TEST_ROOT/keys/one/key.pub"
  unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY
}

ss_teardown() {
  local pid
  # Guix restores read-only trees, which bats could not remove.
  if [[ -d "${TEST_ROOT:-}" ]]; then
    find "$TEST_ROOT" -type d ! -perm -u+w -exec chmod u+w {} +
  fi
  for pid in "${SS_SERVERS[@]}"; do
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  done
}

# ss_tree DIR TEXT: a small tree with a file, an executable and a symlink.
ss_tree() {
  mkdir -p "$1/bin" "$1/lib"
  printf 'image of %s\n' "$2" >"$1/bzImage"
  head -c 65536 /dev/urandom >"$1/lib/module.ko"
  printf '#!/bin/sh\necho %s\n' "$2" >"$1/bin/tool"
  chmod 755 "$1/bin/tool"
  ln -s ../bzImage "$1/bin/image"
}

# ss_artifact NAME CHAR [REFERENCE...]: build an artifact in
# TEST_ROOT/NAME/artifact from a new tree in TEST_ROOT/NAME/tree, under the
# made-up store path of hash CHAR.
ss_artifact() {
  local name=$1 c=$2 dir sum facts
  shift 2
  dir="$TEST_ROOT/$name"
  mkdir -p "$dir/artifact"
  ss_tree "$dir/tree" "$name"
  facts=$(guix repl -- "$SS_FIXTURES/make-artifact.scm" "$dir/tree" "$dir/artifact")
  sum=$(sha256sum "$dir/artifact/kernel.nar.zst")
  jq -n --arg store_path "$(ss_store_path "$c")" \
    --arg nar_hash "${facts% *}" --argjson nar_size "${facts#* }" \
    --arg sha "${sum%% *}" \
    --argjson size "$(stat -c %s "$dir/artifact/kernel.nar.zst")" \
    --arg guix_commit "$(ss_pinned_guix)" \
    '{commit: ("a" * 40), guix_commit: $guix_commit, store_path: $store_path,
      nar_hash: $nar_hash, nar_size: $nar_size, archive_sha256: $sha,
      archive_size: $size, references: $ARGS.positional}' \
    --args "$@" >"$dir/artifact/kernel.json"
}

# ss_edit NAME FILTER: rewrite that artifact's kernel.json with a jq filter.
ss_edit() {
  local file="$TEST_ROOT/$1/artifact/kernel.json"
  jq "$2" "$file" >"$file.new"
  mv "$file.new" "$file"
}

# ss_publish NAME OUT_DIR [LIVE_DIR [KEY_DIR]]: run the script on that
# artifact. LIVE_DIR is the live site (default: an empty one); KEY_DIR holds the
# key pair (default: keys/one).
ss_publish() {
  local keys=${4:-$TEST_ROOT/keys/one}
  SUBSTITUTE_PUBLIC_KEY="$keys/key.pub" ss_run_script \
    "$TEST_ROOT/$1/artifact" "$keys/key.sec" "$2" "file://${3:-$TEST_ROOT/empty-site}"
}

# ss_serve DIR: serve DIR; sets SS_SITE_URL and SS_HTTP_LOG.
ss_serve() {
  local n=${#SS_SERVERS[@]} port_file i
  port_file="$TEST_ROOT/port.$n"
  SS_HTTP_LOG="$TEST_ROOT/http.$n.log"
  : >"$SS_HTTP_LOG"
  guix repl -- "$SS_FIXTURES/http-server.scm" "$1" "$port_file" "$SS_HTTP_LOG" \
    </dev/null >"$TEST_ROOT/server.$n.out" 2>&1 3>&- &
  SS_SERVERS+=("$!")
  for ((i = 0; i < 600; i++)); do
    [[ -s "$port_file" ]] && break
    kill -0 "${SS_SERVERS[n]}" 2>/dev/null || break
    sleep 0.1
  done
  [[ -s "$port_file" ]] || {
    echo "the HTTP server did not start:" >&2
    cat "$TEST_ROOT/server.$n.out" >&2
    return 1
  }
  SS_SITE_URL="http://127.0.0.1:$(cat "$port_file")"
}

# ss_substitute CHAR [ACL_KEY_DIR]: ask "guix substitute" for the store path of
# hash CHAR from SS_SITE_URL, trusting only the key of ACL_KEY_DIR (default:
# keys/one). Sets SS_DEST, SS_REPLY (what the daemon would read) and
# SS_MESSAGES. Each call has an empty cache. The exit status of guix is
# deliberately not reported: assert on the reply and on the destination.
ss_substitute() {
  local config=${2:-$TEST_ROOT/keys/one} cache dir
  SS_CALLS=$((SS_CALLS + 1))
  dir="$TEST_ROOT/substitute.$SS_CALLS"
  cache="$dir/cache"
  mkdir -p "$cache"
  SS_DEST="$dir/dest"
  # Never let the substituter fall back to /etc/guix or the user's cache.
  [[ "$config" == "$TEST_ROOT"/* && "$cache" == "$TEST_ROOT"/* && -f "$config/acl" ]] || {
    echo "refusing to run guix substitute outside $TEST_ROOT" >&2
    return 1
  }
  echo "substitute $(ss_store_path "$1") $SS_DEST" |
    env GUIX_CONFIGURATION_DIRECTORY="$config" XDG_CACHE_HOME="$cache" \
      _NIX_OPTIONS="substitute-urls=$SS_SITE_URL" \
      timeout 120 guix substitute --substitute \
      4>"$dir/reply" >"$dir/messages" 2>&1 || true
  SS_REPLY=$(cat "$dir/reply")
  SS_MESSAGES=$(cat "$dir/messages")
  echo "reply: $SS_REPLY"
  echo "messages: $SS_MESSAGES"
}

# ss_assert_restored NAME: the last substitute succeeded and restored the tree
# of artifact NAME.
ss_assert_restored() {
  local json="$TEST_ROOT/$1/artifact/kernel.json" hash
  [[ "$SS_REPLY" == "success $(jq -r '"\(.nar_hash) \(.nar_size)"' "$json")" ]] || return 1
  diff -r --no-dereference "$TEST_ROOT/$1/tree" "$SS_DEST" || return 1
  [[ -x "$SS_DEST/bin/tool" && ! -x "$SS_DEST/bzImage" && -L "$SS_DEST/bin/image" ]] || return 1
  hash=$(guix hash -S nar "$SS_DEST") || return 1
  [[ "sha256:$hash" == "$(jq -r .nar_hash "$json")" ]]
}

ss_assert_not_installed() {
  [[ "$SS_REPLY" != *success* && ! -e "$SS_DEST" && ! -L "$SS_DEST" ]]
}

# ss_secret KEY_FILE: the secret value (hexadecimal) of a private key.
ss_secret() {
  local value
  value=$(tr '\n' ' ' <"$1" | sed -n 's/.*(d #\([0-9A-Fa-f]\{32,\}\)#).*/\1/p')
  [[ -n "$value" ]] || {
    echo "cannot find the secret value in $1" >&2
    return 1
  }
  printf '%s\n' "$value"
}
