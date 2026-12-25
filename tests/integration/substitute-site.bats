#!/usr/bin/env bats
# What Guix makes of a site written by scripts/make-substitute-site.sh:
# "guix substitute", the program the daemon calls, reads it over HTTP from
# 127.0.0.1 with a private ACL and throwaway keys. Needs the system guix,
# offline; no daemon, root or /etc/guix.
# Fixtures: tests/fixtures/substitute-site/.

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
  common_setup
  ss_setup
  A=$(ss_hash a)
  B=$(ss_hash b)
}

teardown() {
  ss_teardown
  common_teardown
}

# publish_and_serve: publish artifact "a", serve the site and check that Guix
# takes it as published, so that a later refusal is about the alteration.
publish_and_serve() {
  ss_artifact a a
  ss_publish a "$SS_OUT"
  ss_assert_ok
  ss_serve "$SS_OUT"
  ss_substitute a
  ss_assert_restored a
}

@test "CI-T150 Guix with the key authorized restores an identical tree" {
  ss_artifact a a
  ss_publish a "$SS_OUT"
  ss_assert_ok
  ss_serve "$SS_OUT"
  ss_substitute a
  ss_assert_restored a
}

@test "CI-T151 Guix with another key authorized refuses the kernel without downloading it" {
  publish_and_serve
  : >"$SS_HTTP_LOG"
  ss_substitute a "$TEST_ROOT/keys/two"
  [[ "$SS_MESSAGES" == *"no valid substitute"* ]]
  ss_assert_not_installed
  command grep -qx "/$A.narinfo" "$SS_HTTP_LOG"
  run command grep -F /nar/ "$SS_HTTP_LOG"
  [[ "$status" -eq 1 ]]
}

@test "CI-T152 Guix refuses a narinfo whose NarHash was changed" {
  publish_and_serve
  sed -i "s/^NarHash: .*/NarHash: sha256:$(ss_hash 1)11111111111111111111/" "$SS_OUT/$A.narinfo"
  ss_substitute a
  [[ "$SS_MESSAGES" == *"no valid substitute"* ]]
  ss_assert_not_installed
}

@test "CI-T152 Guix refuses a narinfo whose References were changed" {
  publish_and_serve
  local reference
  reference=$(ss_store_path c bash-5.1.16)
  sed -i "s|^References: .*|References: ${reference##*/}|" "$SS_OUT/$A.narinfo"
  command grep -qx "References: ${reference##*/}" "$SS_OUT/$A.narinfo"
  ss_substitute a
  [[ "$SS_MESSAGES" == *"no valid substitute"* ]]
  ss_assert_not_installed
}

@test "CI-T153 an archive replaced by another valid one is reported as a hash mismatch and not installed" {
  publish_and_serve
  ss_artifact other b
  cp "$TEST_ROOT/other/artifact/kernel.nar.zst" "$SS_OUT/$(ss_field "$SS_OUT/$A.narinfo" URL)"
  ss_substitute a
  [[ "$SS_REPLY" == "hash-mismatch "* ]]
  ss_assert_not_installed
}

@test "CI-T153 an archive with one corrupted byte is not installed" {
  publish_and_serve
  local archive offset byte
  archive="$SS_OUT/$(ss_field "$SS_OUT/$A.narinfo" URL)"
  offset=$(($(stat -c %s "$archive") / 2))
  byte=$(od -An -tu1 -j "$offset" -N1 "$archive")
  printf '%b' "\\x$(printf '%02x' $((byte ^ 255)))" |
    dd of="$archive" bs=1 seek="$offset" conv=notrunc status=none
  ss_substitute a
  ss_assert_not_installed
}

# assert_key_refused KEY_FILE SECRET...: publishing with KEY_FILE is refused and
# none of SECRET... is echoed.
assert_key_refused() {
  local key=$1 secret
  shift
  chmod 600 "$key"
  ss_run_script "$TEST_ROOT/a/artifact" "$key" "$SS_OUT" "file://$TEST_ROOT/empty-site"
  ss_assert_refused "$SS_OUT"
  for secret in "$@"; do
    [[ "${output^^}${stderr^^}" != *"${secret^^}"* ]] || {
      echo "the key's content was echoed" >&2
      return 1
    }
  done
}

@test "CI-T154 a key file that is garbage is refused without echoing it" {
  ss_artifact a a
  echo '(private-key GARBAGE-MARKER-5d1e (((' >"$TEST_ROOT/garbage"
  assert_key_refused "$TEST_ROOT/garbage" GARBAGE-MARKER-5d1e
}

@test "CI-T154 a truncated private key is refused without echoing it" {
  local secret text
  ss_artifact a a
  secret=$(ss_secret "$TEST_ROOT/keys/one/key.sec")
  text=$(cat "$TEST_ROOT/keys/one/key.sec")
  # Drop the closing parentheses: the secret value is still all there.
  while [[ "$text" == *[\)[:space:]] ]]; do text=${text%?}; done
  printf '%s' "$text" >"$TEST_ROOT/truncated"
  command grep -qF "$secret" "$TEST_ROOT/truncated"
  assert_key_refused "$TEST_ROOT/truncated" "$secret"
}

@test "CI-T154 a public key given as the private key is refused without echoing it" {
  local value
  ss_artifact a a
  cp "$TEST_ROOT/keys/one/key.pub" "$TEST_ROOT/public-as-secret"
  value=$(tr '\n' ' ' <"$TEST_ROOT/public-as-secret" | sed -n 's/.*(q #\([0-9A-Fa-f]*\)#).*/\1/p')
  [[ ${#value} -ge 32 ]]
  assert_key_refused "$TEST_ROOT/public-as-secret" "$value"
}

@test "CI-T155 a private key that does not match the public key is refused" {
  ss_artifact a a
  ss_publish a "$TEST_ROOT/w/control"
  ss_assert_ok
  mv "$TEST_ROOT/w/control" "$TEST_ROOT/control"
  SUBSTITUTE_PUBLIC_KEY="$TEST_ROOT/keys/two/key.pub" ss_run_script \
    "$TEST_ROOT/a/artifact" "$TEST_ROOT/keys/one/key.sec" "$SS_OUT" "file://$TEST_ROOT/empty-site"
  ss_assert_refused "$SS_OUT"
}

@test "CI-T156 a nar_hash that is not the archive's is refused" {
  ss_artifact a a
  ss_edit a '.nar_hash = "sha256:" + ("1" * 52)'
  ss_publish a "$SS_OUT"
  ss_assert_refused "$SS_OUT"
}

@test "CI-T156 a nar_size that is not the archive's is refused" {
  ss_artifact a a
  ss_edit a '.nar_size += 8'
  ss_publish a "$SS_OUT"
  ss_assert_refused "$SS_OUT"
}

@test "CI-T157 after publishing a second kernel over the first, Guix restores both" {
  ss_artifact a a
  ss_artifact b b
  ss_publish a "$TEST_ROOT/w/first"
  ss_assert_ok
  ss_publish b "$SS_OUT" "$TEST_ROOT/w/first"
  ss_assert_ok
  ss_assert_site "$SS_OUT" "$B" "$A"
  ss_serve "$SS_OUT"
  ss_substitute a
  ss_assert_restored a
  ss_substitute b
  ss_assert_restored b
}

@test "CI-T157 a previous kernel signed by another key is dropped" {
  ss_artifact a a
  ss_artifact b b
  ss_publish a "$TEST_ROOT/w/first" "" "$TEST_ROOT/keys/two"
  ss_assert_ok
  ss_publish b "$SS_OUT" "$TEST_ROOT/w/first"
  ss_assert_ok
  ss_assert_site "$SS_OUT" "$B"
  ss_serve "$SS_OUT"
  ss_substitute b
  ss_assert_restored b
}

# The script refuses a kernel with references (unit CI-T189), so this one asks
# the signer itself and serves what it prints.
@test "CI-T158 references are signed as base names" {
  local first second signed sum site="$TEST_ROOT/site"
  first=$(ss_store_path c bash-5.1.16)
  second=$(ss_store_path d glibc-2.41)
  ss_artifact a a "$first" "$second"
  sum=$(sha256sum "$TEST_ROOT/a/artifact/kernel.nar.zst")
  mkdir -p "$site/nar"
  cp "$TEST_ROOT/a/artifact/kernel.nar.zst" "$site/nar/${sum%% *}.nar.zst"
  echo 'StoreDir: /gnu/store' >"$site/nix-cache-info"
  guix repl -- "$REPO_ROOT/scripts/lib/substitute-narinfo.scm" sign \
    "$TEST_ROOT/keys/one/key.sec" "$TEST_ROOT/keys/one/key.pub" \
    "$TEST_ROOT/a/artifact/kernel.json" "$TEST_ROOT/a/artifact/kernel.nar.zst" \
    "nar/${sum%% *}.nar.zst" >"$site/$A.narinfo"
  signed=$(sed '/^Signature:/,$d' "$site/$A.narinfo")
  echo "$signed"
  [[ "$(sed -n 's/^References: //p' <<<"$signed" | tr ' ' '\n' | sort)" == \
    "$(printf '%s\n' "${first##*/}" "${second##*/}" | sort)" ]]
  ss_serve "$site"
  ss_substitute a
  ss_assert_restored a
}

# assert_secret_absent SECRET DIR: not in the last run's output, in the site at
# DIR or in its decoded signatures.
assert_secret_absent() {
  local narinfo
  [[ "${output^^}${stderr^^}" != *"${1^^}"* ]] || {
    echo "the secret value is in the output" >&2
    return 1
  }
  if [[ -e "$2" ]]; then
    if command grep -raqiF "$1" "$2"; then
      echo "the secret value is in the site" >&2
      return 1
    fi
    for narinfo in "$2"/*.narinfo; do
      if ss_field "$narinfo" Signature | cut -d';' -f3 | base64 -d |
        command grep -aqiF "$1"; then
        echo "the secret value is in a signature" >&2
        return 1
      fi
    done
  fi
}

@test "CI-T159 the private key's secret value is in no output or site file" {
  local secret
  secret=$(ss_secret "$TEST_ROOT/keys/one/key.sec")
  ss_artifact a a
  ss_publish a "$TEST_ROOT/w/first"
  ss_assert_ok
  assert_secret_absent "$secret" "$TEST_ROOT/w/first"

  # On a refusal by the signer too.
  ss_edit a '.nar_size += 8'
  ss_publish a "$SS_OUT"
  [[ "$status" -ne 0 && ! -e "$SS_OUT" ]]
  assert_secret_absent "$secret" "$SS_OUT"
}

# No SUBSTITUTE_EXPECTED_PATH here: the real guix computes this checkout's
# kernel. The test computes it too, the same way but on its own.
@test "CI-T192 without the variable a made-up kernel is refused, naming the path the checkout yields, and nothing is built" {
  local expected other existed=0
  cat >"$TEST_ROOT/expected.scm" <<'SCM'
(use-modules (guix store) (guix packages) (guix derivations)
             (thinkpad-p14s-gen1-amd packages linux))
(with-store store
  (display (derivation->output-path
            (package-derivation store linux-thinkpad-p14s-gen1-amd
                                #:graft? #f))))
SCM
  expected=$(guix repl -L "$REPO_ROOT/channel" -- "$TEST_ROOT/expected.scm")
  [[ "$expected" == /gnu/store/*-linux-thinkpad-p14s-gen1-amd-* ]]
  [[ ! -e "$expected" ]] || existed=1
  # The same name and version, another hash.
  other="/gnu/store/$(ss_hash a)-${expected#*-}"
  ss_artifact a a
  ss_edit a ".store_path = \"$other\""
  SS_EXPECTED=none
  ss_publish a "$SS_OUT"
  ss_assert_refused "$SS_OUT"
  [[ "$stderr" == *"$expected"* && "$stderr" == *"$other"* ]]
  [[ "$existed" -eq 1 || ! -e "$expected" ]]
}
