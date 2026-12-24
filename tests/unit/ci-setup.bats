#!/usr/bin/env bats
# ci/setup-guix.sh installs a pinned Guix from a verified tarball and a vendored
# installer (ci/vendor/guix-install.sh, never downloaded)
# and pulls the pinned channels; ci/channels.lock, ci/guix-install.lock and
# ci/guix-release-keys.asc are the pins. Fixtures: tests/fixtures/ci-setup/.

bats_require_minimum_version 1.5.0

setup_file() {
  load ../helpers/common
  load ../fixtures/ci-setup/lib
  cs_make_keys
}

teardown_file() {
  load ../helpers/common
  load ../fixtures/ci-setup/lib
  cs_kill_agents
}

setup() {
  load ../helpers/common
  load ../fixtures/ci-setup/lib
  common_setup
  cs_setup
}

teardown() {
  common_teardown
}

# assert_nothing_installed: the installer never ran and no pull happened.
assert_nothing_installed() {
  [[ "$status" -ne 0 ]]
  if cs_installer_ran; then
    echo "installer ran" >&2
    return 1
  fi
  if cs_log_has_pull; then
    echo "guix pull ran" >&2
    return 1
  fi
}

@test "CI-T1 verified inputs install Guix with the tarball and pull the pinned channels" {
  cs_run
  [[ "$status" -eq 0 ]]
  [[ "$(wc -l <"$CS_OUT/installer.ran")" -eq 1 ]]
  cmp "$CS_OUT/binary-copy" "$CS_MIRROR/$CS_TARBALL"

  local pull profile
  pull=$(command grep '^guix pull ' "$STUB_LOG")
  [[ "$(printf '%s\n' "$pull" | wc -l)" -eq 1 ]]
  [[ "$pull" == *" --channels=$CS_REPO/ci/channels.lock"* ]]
  [[ "$pull" != *--disable-authentication* ]]
  profile=$(cs_pull_profile)
  [[ "$profile" == "$RUNNER_TEMP"/* ]]
  command grep -Fxq "$profile/bin" "$GITHUB_PATH"
}

@test "CI-T2 the installer is given empty answers on stdin" {
  cs_run
  [[ "$status" -eq 0 ]]
  [[ "$(cat "$CS_OUT/stdin")" == $'[]\n[]\n[]' ]]
}

@test "CI-T3 a tarball checksum mismatch stops before the installer and the pull" {
  cs_lock_set GUIX_TARBALL_SHA256 "$(printf '0%.0s' {1..64})"
  cs_run
  assert_nothing_installed
  [[ "$stderr" == *"$CS_TARBALL"* ]]
  [[ "$stderr" =~ [Mm]ismatch ]]
}

@test "CI-T4 a tampered vendored installer stops before the installer runs" {
  echo "# tampered" >>"$CS_INSTALLER"
  cs_run
  assert_nothing_installed
  [[ "$stderr" =~ [Mm]ismatch ]]
  [[ "$stderr" == *guix-install.sh* ]]
}

@test "CI-T5 a valid signature by an unpinned key is rejected" {
  cs_sign "$BATS_FILE_TMPDIR/keyU" "$CS_MIRROR/$CS_TARBALL" "$CS_MIRROR/$CS_TARBALL.sig"
  cs_write_keys A B C U
  cs_run
  assert_nothing_installed
  [[ "$stderr" =~ [Nn]ot\ pinned|unpinned ]]
}

@test "CI-T6 a signature over other bytes is rejected even when the checksum matches" {
  echo "other bytes" >"$CS_WORK/other"
  cs_sign "$BATS_FILE_TMPDIR/keyA" "$CS_WORK/other" "$CS_MIRROR/$CS_TARBALL.sig"
  cs_run
  assert_nothing_installed
}

@test "CI-T7 a signature made by a subkey of a pinned key is accepted" {
  cs_write_keys S B C
  cs_write_lock S B C
  cs_sign "$BATS_FILE_TMPDIR/keyS" "$CS_MIRROR/$CS_TARBALL" "$CS_MIRROR/$CS_TARBALL.sig" \
    "$(cs_subkey_fpr "$BATS_FILE_TMPDIR/keyS")!"
  cs_run
  [[ "$status" -eq 0 ]]
  cs_installer_ran
}

@test "CI-T8 a missing signature file fails naming its URL" {
  rm "$CS_MIRROR/$CS_TARBALL.sig"
  cs_run
  assert_nothing_installed
  [[ "$stderr" == *"$CI_GUIX_MIRROR/$CS_TARBALL.sig"* ]]
}

@test "CI-T9 a download timeout fails naming the tarball URL" {
  export CURL_STUB_TIMEOUT_MATCH="$CS_TARBALL"
  cs_run
  assert_nothing_installed
  [[ "$stderr" == *"$CI_GUIX_MIRROR/$CS_TARBALL"* ]]
}

@test "CI-T10 exactly two curl calls, tarball and signature, each with a maximum time" {
  cs_run
  [[ "$status" -eq 0 ]]
  local n=0 line saw_tar=0 saw_sig=0
  while IFS= read -r line; do
    n=$((n + 1))
    [[ "$line" =~ (^|\ )(--max-time|-m)\  ]] || {
      echo "no max time: $line" >&2
      return 1
    }
    [[ "$line" != *codeberg* ]] || {
      echo "call to codeberg: $line" >&2
      return 1
    }
    [[ "$line" == *"$CS_TARBALL.sig"* ]] && saw_sig=1
    [[ "$line" == *"$CS_TARBALL" ]] && saw_tar=1
  done < <(command grep '^curl ' "$STUB_LOG")
  [[ "$n" -eq 2 ]]
  [[ "$saw_tar" -eq 1 && "$saw_sig" -eq 1 ]]
}

@test "CI-T11 a lock without the installer checksum fails before any download" {
  cs_lock_drop GUIX_INSTALLER_SHA256
  cs_run
  assert_nothing_installed
  [[ "$stderr" == *GUIX_INSTALLER_SHA256* ]]
  if command grep -q '^curl ' "$STUB_LOG"; then
    echo "curl was called" >&2
    return 1
  fi
}

@test "CI-T12 a failing guix pull makes the setup fail" {
  export CI_FIXTURE_PULL_FAIL=1
  cs_run
  [[ "$status" -ne 0 ]]
  cs_log_has_pull
}

@test "CI-T13 the setup reports the pulled Guix with guix describe on the profile" {
  cs_run
  [[ "$status" -eq 0 ]]
  local profile line
  profile=$(cs_pull_profile)
  [[ -n "$profile" ]]
  line=$(command grep '^guix describe' "$STUB_LOG")
  [[ "$line" == *"$profile"* ]]
}

@test "CI-T14 ci/channels.lock pins one authenticated guix channel outside channel/" {
  local f="$REPO_ROOT/ci/channels.lock" flat
  [[ -f "$f" ]]
  [[ ! -e "$REPO_ROOT/channel/channels.lock" ]]
  [[ "$(command grep -oE '\(channel([[:space:]]|$)' "$f" | wc -l)" -eq 1 ]]
  command grep -qE "\(name '?guix\)" "$f"
  command grep -qE '\(commit "[0-9a-f]{40}"\)' "$f"
  command grep -q '"9edb3f66fd807b096b48283debdcddccfea34bad"' "$f"
  flat=$(tr -s '[:space:]' ' ' <"$f")
  [[ "$flat" == *'"BBB0 2DDF 2CEA F6A8 0D1D E643 A2A0 6DF2 A33A 54FA"'* ]]
}

@test "CI-T15 ci/guix-install.lock pins tarball, vendored installer and three release keys" {
  local f="$REPO_ROOT/ci/guix-install.lock" k v commit
  [[ -f "$f" ]]
  [[ "$(cs_lock_value "$f" GUIX_TARBALL)" =~ ^guix-binary-[0-9][0-9A-Za-z.+-]*\.x86_64-linux\.tar\.xz$ ]]
  for k in GUIX_TARBALL_SHA256 GUIX_INSTALLER_SHA256; do
    [[ "$(cs_lock_value "$f" "$k")" =~ ^[0-9a-f]{64}$ ]]
  done
  commit=$(cs_lock_value "$f" GUIX_INSTALLER_COMMIT)
  [[ "$commit" =~ ^[0-9a-f]{40}$ ]]
  if command grep -q '^GUIX_INSTALLER_URL=' "$f"; then
    echo "lock still has GUIX_INSTALLER_URL" >&2
    return 1
  fi
  [[ "$(for k in 1 2 3; do
    v=$(cs_lock_value "$f" "GUIX_KEY_FINGERPRINT_$k")
    [[ "$v" =~ ^[0-9A-Fa-f]{40}$ ]] && echo "${v^^}"
  done | sort -u | wc -l)" -eq 3 ]]
}

@test "CI-T15c the vendored installer matches the lock checksum and its signing keys match the lock" {
  local lock="$REPO_ROOT/ci/guix-install.lock" inst="$REPO_ROOT/ci/vendor/guix-install.sh"
  local got expected k
  [[ -f "$inst" ]]
  got=$(sha256sum "$inst")
  [[ "${got%% *}" == "$(cs_lock_value "$lock" GUIX_INSTALLER_SHA256)" ]]
  expected=$(for k in 1 2 3; do
    cs_lock_value "$lock" "GUIX_KEY_FINGERPRINT_$k" | tr '[:lower:]' '[:upper:]'
  done | sort)
  got=$(command grep -E '^GPG_SIGNING_KEYS\[' "$inst" |
    command grep -oE '\b[0-9A-Fa-f]{40}\b' | tr '[:lower:]' '[:upper:]' | sort)
  [[ "$(printf '%s\n' "$got" | wc -l)" -eq 3 ]]
  [[ "$got" == "$expected" ]]
}

@test "CI-T15b ci/guix-release-keys.asc holds exactly the pinned fingerprints" {
  local lock="$REPO_ROOT/ci/guix-install.lock" keys="$REPO_ROOT/ci/guix-release-keys.asc"
  local home="$TEST_ROOT/keycheck" k expected got
  [[ -f "$lock" && -f "$keys" ]]
  mkdir -p "$home" && chmod 700 "$home"
  expected=$(for k in 1 2 3; do
    cs_lock_value "$lock" "GUIX_KEY_FINGERPRINT_$k" | tr '[:lower:]' '[:upper:]'
  done | sort)
  got=$(GNUPGHOME="$home" gpg --batch --show-keys --with-colons "$keys" |
    awk -F: '$1 == "pub" { p = 1; next } $1 == "sub" { p = 0 } p && $1 == "fpr" { print $10; p = 0 }' |
    sort)
  [[ "$(printf '%s\n' "$got" | wc -l)" -eq 3 ]]
  [[ "$got" == "$expected" ]]
}

@test "CI-T16 a run leaves the repo copy unchanged and downloads under the runner temp or TMPDIR" {
  local before
  before=$(tree_checksum "$CS_REPO")
  unset CI_GUIX_LOCK CI_GUIX_KEYS
  cs_run
  [[ "$status" -eq 0 ]]
  [[ "$(tree_checksum "$CS_REPO")" == "$before" ]]
  local name
  name=$(cat "$CS_OUT/binary-name")
  [[ "$name" == "$RUNNER_TEMP"/* || "$name" == "$TMPDIR"/* ]]
}

# assert_refused_before_download: nothing installed and curl was never called.
assert_refused_before_download() {
  assert_nothing_installed
  if command grep -q '^curl ' "$STUB_LOG"; then
    echo "curl was called" >&2
    return 1
  fi
}

@test "CI-T81 a successful run adds the CA settings for later steps to GITHUB_ENV" {
  echo "EXISTING=1" >"$GITHUB_ENV"
  cs_run
  [[ "$status" -eq 0 ]]
  local got expected
  got=$(sort "$GITHUB_ENV")
  expected=$(printf '%s\n' \
    "EXISTING=1" \
    "SSL_CERT_DIR=$CI_GUIX_CERT_DIR" \
    "SSL_CERT_FILE=$CI_GUIX_CERT_DIR/ca-certificates.crt" \
    "GIT_SSL_CAINFO=$CI_GUIX_CERT_DIR/ca-certificates.crt" | sort)
  [[ "$got" == "$expected" ]] || {
    printf 'GITHUB_ENV holds:\n%s\n' "$got" >&2
    return 1
  }
}

@test "CI-T82 an unset GITHUB_ENV stops the setup before any download" {
  unset GITHUB_ENV
  cs_run
  assert_refused_before_download
  [[ "$stderr" == *"GITHUB_ENV is not set"* ]]
}

@test "CI-T83 a missing CA bundle stops the setup before any download" {
  rm "$CI_GUIX_CERT_DIR/ca-certificates.crt"
  echo "EXISTING=1" >"$GITHUB_ENV"
  cs_run
  assert_refused_before_download
  [[ "$stderr" == *"$CI_GUIX_CERT_DIR/ca-certificates.crt"* ]]
  [[ "$(cat "$GITHUB_ENV")" == "EXISTING=1" ]]
}

@test "CI-T84 an empty CA bundle stops the setup before any download" {
  : >"$CI_GUIX_CERT_DIR/ca-certificates.crt"
  echo "EXISTING=1" >"$GITHUB_ENV"
  cs_run
  assert_refused_before_download
  [[ "$stderr" == *"$CI_GUIX_CERT_DIR/ca-certificates.crt"* ]]
  [[ "$(cat "$GITHUB_ENV")" == "EXISTING=1" ]]
}
