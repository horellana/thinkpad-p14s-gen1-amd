# shellcheck shell=bash
# The SS_* variables are used by the tests.
# shellcheck disable=SC2034
# Fixtures for tests/unit/make-substitute-site.bats. Load after
# tests/helpers/common and common.bash. guix is a stub (bin/guix), curl is a
# logging wrapper, sleep only notes the pause (bin/sleep), and the live site is a
# directory read over file://.

# ss_setup: call after common_setup.
ss_setup() {
  SS_ART="$TEST_ROOT/artifact"
  SS_KEY="$TEST_ROOT/keys/secret"
  SS_LIVE="$TEST_ROOT/live"
  SS_URL="file://$SS_LIVE"
  SS_OUT="$TEST_ROOT/w/out"
  SS_MARKER=SECRET-KEY-MARKER-7f3a9c
  mkdir -p "$SS_ART" "$TEST_ROOT/keys" "$SS_LIVE/nar" "$TEST_ROOT/w" "$TEST_ROOT/cwd"
  echo "fake secret key $SS_MARKER" >"$SS_KEY"
  chmod 600 "$SS_KEY"
  export SUBSTITUTE_PUBLIC_KEY="$TEST_ROOT/keys/public"
  echo "fake public key one" >"$SUBSTITUTE_PUBLIC_KEY"
  SS_REAL_CURL=$(command -v curl)
  export SS_REAL_CURL
  export PATH="$SS_FIXTURES/bin:$PATH"
  export STUB_LOG="$TEST_ROOT/stub.log"
  : >"$STUB_LOG"
  : >"$STUB_LOG.events"
  unset STUB_SIGN_FAIL STUB_CURL_TIMEOUT STUB_EXPECTED_OUTPUT STUB_EXPECTED_STATUS SS_EXPECTED
  unset STUB_HTTP STUB_NEWEST_COMMIT STUB_NEWEST_OUTPUT STUB_NEWEST_STATUS SUBSTITUTE_GUIX_COMMIT
}

# ss_artifact CHAR [TEXT]: write an artifact whose store path has hash CHAR.
# The archive is not real zstd: the unit environment has none, and the stubbed
# signer does not read it. TEXT changes its content.
ss_artifact() {
  local sum
  printf 'archive of %s %s\n0123456789\n' "$1" "${2:-}" >"$SS_ART/kernel.nar.zst"
  sum=$(sha256sum "$SS_ART/kernel.nar.zst")
  jq -n --arg store_path "$(ss_store_path "$1")" \
    --arg nar_hash "sha256:$(ss_hash 1)11111111111111111111" \
    --arg sha "${sum%% *}" \
    --argjson size "$(stat -c %s "$SS_ART/kernel.nar.zst")" \
    --arg guix_commit "$(ss_pinned_guix)" \
    '{commit: ("a" * 40), guix_commit: $guix_commit, store_path: $store_path,
      nar_hash: $nar_hash, nar_size: 4096, archive_sha256: $sha,
      archive_size: $size, references: []}' >"$SS_ART/kernel.json"
}

# ss_edit FILTER: rewrite the artifact's kernel.json with a jq filter.
ss_edit() {
  jq "$1" "$SS_ART/kernel.json" >"$TEST_ROOT/kernel.json.new"
  cp "$TEST_ROOT/kernel.json.new" "$SS_ART/kernel.json"
}

# ss_live_kernel CHAR [NAME]: put a validly signed previous kernel on the live site,
# without listing it.
ss_live_kernel() {
  local archive="$TEST_ROOT/previous.nar.zst" sum description="$TEST_ROOT/previous.json"
  printf 'previous kernel %s\nabcdefghij\n' "$1" >"$archive"
  sum=$(sha256sum "$archive")
  sum=${sum%% *}
  jq -n --arg store_path "$(ss_store_path "$1" "${2-}")" \
    '{store_path: $store_path, nar_hash: ("sha256:" + "2" * 52),
      nar_size: 100, references: []}' >"$description"
  env -u STUB_LOG -u STUB_SIGN_FAIL "$SS_FIXTURES/bin/guix" repl -- \
    /stub/scripts/lib/substitute-narinfo.scm sign "$SS_KEY" \
    "$SUBSTITUTE_PUBLIC_KEY" "$description" "$archive" "nar/$sum.nar.zst" \
    >"$SS_LIVE/$(ss_hash "$1").narinfo"
  cp "$archive" "$SS_LIVE/nar/$sum.nar.zst"
}

# ss_live_index NAME...: the live kernels.json, newest first.
ss_live_index() {
  jq -n '{schema: 1, kernels: $ARGS.positional}' --args "$@" >"$SS_LIVE/kernels.json"
}

# ss_live CHAR...: previous kernels, listed newest first.
ss_live() {
  local c names=()
  for c in "$@"; do
    ss_live_kernel "$c"
    names+=("$(ss_hash "$c")")
  done
  ss_live_index "${names[@]}"
}

# ss_archive_of CHAR: path, relative to the live site, of that kernel's archive.
ss_archive_of() { ss_field "$SS_LIVE/$(ss_hash "$1").narinfo" URL; }

# ss_assert_kept CHAR...: these previous kernels are in the site byte for byte.
ss_assert_kept() {
  local c url
  for c in "$@"; do
    url=$(ss_archive_of "$c") || return 1
    cmp "$SS_LIVE/$(ss_hash "$c").narinfo" "$SS_OUT/$(ss_hash "$c").narinfo" || return 1
    cmp "$SS_LIVE/$url" "$SS_OUT/$url" || return 1
  done
}

# ss_over_http: the live site is read over HTTPS from now on (see bin/curl), so
# that it can answer with a status.
ss_over_http() {
  SS_URL=https://site.test
  export STUB_HTTP_ROOT=$SS_LIVE
}

ss_run() { ss_run_script "$SS_ART" "$SS_KEY" "$SS_OUT" "$SS_URL"; }

# ss_signed: how many times the stubbed signer was asked to sign.
ss_signed() { command grep -c '^guix .*substitute-narinfo\.scm sign ' "$STUB_LOG" || true; }

# ss_reset: forget the previous run, for tests that loop over inputs.
ss_reset() {
  rm -rf "${SS_OUT:?}"
  : >"$STUB_LOG"
  : >"$STUB_LOG.events"
}
