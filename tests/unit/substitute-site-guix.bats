#!/usr/bin/env bats
# scripts/make-substitute-site.sh with two Guix revisions (CI-T420 to CI-T429):
# the one of ci/channels.lock, which is the guix on PATH, and a newer one that
# CI resolved and names in SUBSTITUTE_GUIX_COMMIT. The description's
# guix_commit says which of them built the kernel. And what stays on a full
# site: at most five kernels, those of the published version first.
# Fixtures: tests/fixtures/substitute-site/; its guix stub answers per Guix
# revision, the newer one through "guix time-machine".

# Variables and output from "run" are per test in bats.
# shellcheck disable=SC2030,SC2031,SC2034,SC2154

bats_require_minimum_version 1.5.0

NEWEST=fedcba9876543210fedcba9876543210fedcba98
OTHER=0123456789012345678901234567890123456789

setup() {
  load ../helpers/common
  load ../fixtures/substitute-site/common
  load ../fixtures/substitute-site/unit
  common_setup
  ss_setup
  NEW=$(ss_hash n)
  PINNED=$(ss_pinned_guix)
  [[ "$PINNED" =~ ^[0-9a-f]{40}$ && "$PINNED" != "$NEWEST" ]]
}

teardown() {
  common_teardown
}

# two_revisions PINNED_CHAR NEWEST_CHAR: the path each Guix computes for this
# checkout, computed by the helper and not given by SUBSTITUTE_EXPECTED_PATH.
two_revisions() {
  SS_EXPECTED=none
  export STUB_NEWEST_COMMIT=$NEWEST
  STUB_EXPECTED_OUTPUT="$(ss_store_path "$1")"$'\n'
  STUB_NEWEST_OUTPUT="$(ss_store_path "$2")"$'\n'
  export STUB_EXPECTED_OUTPUT STUB_NEWEST_OUTPUT
}

# built_by COMMIT [CHAR]: an artifact of kernel CHAR (default n) built with that
# Guix.
built_by() {
  ss_artifact "${2:-n}"
  ss_edit ".guix_commit = \"$1\""
}

assert_refused_unsigned() {
  ss_assert_refused "$SS_OUT"
  [[ "$(ss_signed)" -eq 0 ]] || {
    echo "the signer was called" >&2
    return 1
  }
}

time_machine_calls() { command grep '^guix time-machine ' "$STUB_LOG" || true; }

# live SPEC...: the previous kernels of the live site, newest first. SPEC is
# CHAR:VERSION.
live() {
  local spec names=()
  for spec in "$@"; do
    ss_live_kernel "${spec%:*}" "linux-thinkpad-p14s-gen1-amd-${spec#*:}"
    names+=("$(ss_hash "${spec%:*}")")
  done
  ss_live_index "${names[@]}"
}

# publishes CHAR...: the run succeeds and the site holds the new kernel n and
# then exactly these previous ones, unchanged.
publishes() {
  local c hashes=()
  ss_run
  ss_assert_ok
  for c in "$@"; do hashes+=("$(ss_hash "$c")"); done
  ss_assert_site "$SS_OUT" "$NEW" "${hashes[@]}"
  ss_assert_kept "$@"
}

# ----------------------------------------------- which Guix (CI-T420 to T423)

@test "CI-T420 a kernel of the pinned Guix is checked against the path of the guix at hand, with or without a resolved commit" {
  local resolved
  two_revisions n a
  built_by "$PINNED"
  for resolved in '' "$NEWEST"; do
    echo "resolved: $resolved"
    ss_reset
    SUBSTITUTE_GUIX_COMMIT=$resolved
    export SUBSTITUTE_GUIX_COMMIT
    ss_run
    ss_assert_ok
    ss_assert_site "$SS_OUT" "$NEW"
    [[ -z "$(time_machine_calls)" ]]
  done
}

@test "CI-T420 a kernel of the pinned Guix with the path of the newest one is refused" {
  two_revisions a n
  built_by "$PINNED"
  export SUBSTITUTE_GUIX_COMMIT=$NEWEST
  ss_run
  assert_refused_unsigned
  [[ "$stderr" == *"$(ss_store_path a)"* ]]
}

@test "CI-T421 a kernel of the resolved Guix is checked against the path that Guix computes, and signed" {
  two_revisions a n
  built_by "$NEWEST"
  export SUBSTITUTE_GUIX_COMMIT=$NEWEST
  ss_run
  ss_assert_ok
  ss_assert_site "$SS_OUT" "$NEW"
  [[ "$(ss_signed)" -eq 1 ]]
  [[ -n "$(time_machine_calls)" ]]
}

@test "CI-T421 a kernel of the resolved Guix with the pinned Guix's path is refused, naming both paths" {
  two_revisions n a
  built_by "$NEWEST"
  export SUBSTITUTE_GUIX_COMMIT=$NEWEST
  ss_run
  assert_refused_unsigned
  [[ "$stderr" == *"$(ss_store_path n)"* && "$stderr" == *"$(ss_store_path a)"* ]]
}

@test "CI-T421 a resolved Guix that fails to compute the path signs nothing, even if it printed it" {
  two_revisions a n
  export STUB_NEWEST_STATUS=1
  built_by "$NEWEST"
  export SUBSTITUTE_GUIX_COMMIT=$NEWEST
  ss_run
  assert_refused_unsigned
  # it was asked
  [[ -n "$(time_machine_calls)" ]]
}

@test "CI-T422 a kernel of a third Guix is refused before the key is used and without running that Guix" {
  local resolved
  two_revisions n a
  built_by "$OTHER"
  # the resolved commit is compared, not matched as a pattern
  for resolved in "$NEWEST" '*' '.*' "$NEWEST $OTHER" "$NEWEST"$'\n'"$OTHER"; do
    echo "resolved: $resolved"
    ss_reset
    export SUBSTITUTE_GUIX_COMMIT=$resolved
    ss_run
    assert_refused_unsigned
    [[ -z "$(time_machine_calls)" ]]
  done
}

@test "CI-T423 without a resolved commit only the pinned Guix is accepted" {
  local state
  two_revisions n n
  built_by "$NEWEST"
  for state in unset empty; do
    echo "SUBSTITUTE_GUIX_COMMIT $state"
    ss_reset
    unset SUBSTITUTE_GUIX_COMMIT
    [[ "$state" == unset ]] || export SUBSTITUTE_GUIX_COMMIT=''
    ss_run
    assert_refused_unsigned
  done
  ss_reset
  built_by "$PINNED"
  ss_run
  ss_assert_ok
}

# ------------------------------------------- what stays (CI-T424 to CI-T428)
# The published kernel n is of version 7.3.6.

@test "CI-T424 five kernels stay: four previous ones of older versions are all kept" {
  ss_artifact n
  live a:7.3.5 b:7.3.4 c:7.3.3 d:7.3.2
  publishes a b c d
}

@test "CI-T424 the sixth kernel leaves the index, its narinfo and its archive" {
  ss_artifact n
  live a:7.3.5 b:7.3.4 c:7.3.3 d:7.3.2 f:7.3.1
  publishes a b c d
}

@test "CI-T424 a live index longer than the site makes does not have more than five kernels read" {
  ss_artifact n
  live a:7.3.5 b:7.3.4 c:7.3.3 d:7.3.2 f:7.3.1 g:7.2.9 h:7.2.8 i:7.2.7
  publishes a b c d
  [[ "$(command grep -c '^curl .*\.narinfo' "$STUB_LOG")" -le 5 ]]
}

@test "CI-T425 on a full site the oldest kernel of another version goes, not an older one of this version" {
  ss_artifact n
  # 7.3.60 and 7.3 are other versions than 7.3.6, although one holds the other
  live a:7.3 b:7.3.6 c:7.3.60 d:7.3.6 f:7.3.6
  publishes a b d f
}

@test "CI-T425 of two kernels of other versions the older one goes first" {
  ss_artifact n
  live a:7.3.5 b:7.3.4 c:7.3.6 d:7.3.6 f:7.3.6
  publishes a c d f
}

@test "CI-T426 a kernel of the published version that is the oldest stays, when the pinned Guix publishes" {
  two_revisions n a
  built_by "$PINNED"
  live a:7.3.5 b:7.3.4 c:7.3.3 d:7.3.2 f:7.3.6
  publishes a b c f
}

@test "CI-T426 a kernel of the published version that is the oldest stays, when the newest Guix publishes" {
  two_revisions f n
  built_by "$NEWEST"
  export SUBSTITUTE_GUIX_COMMIT=$NEWEST
  live a:7.3.5 b:7.3.4 c:7.3.3 d:7.3.2 f:7.3.6
  publishes a b c f
}

@test "CI-T426 on a site full of this version the pinned Guix's kernel stays although it is the oldest" {
  # p is the path the pinned Guix computes
  two_revisions p n
  built_by "$NEWEST"
  export SUBSTITUTE_GUIX_COMMIT=$NEWEST
  live a:7.3.6 b:7.3.6 c:7.3.6 d:7.3.6 p:7.3.6
  publishes a b c p
}

@test "CI-T427 when both Guix revisions give the same path it is listed once, first" {
  two_revisions n n
  built_by "$NEWEST"
  export SUBSTITUTE_GUIX_COMMIT=$NEWEST
  live b:7.3.6 n:7.3.6 a:7.3.6
  # the same path, built again: the new archive replaces the old one
  ss_run
  ss_assert_ok
  ss_assert_site "$SS_OUT" "$NEW" "$(ss_hash b)" "$(ss_hash a)"
  cmp "$SS_ART/kernel.nar.zst" "$SS_OUT/$(ss_field "$SS_OUT/$NEW.narinfo" URL)"
}

@test "CI-T428 kernels of this version that do not verify are dropped with a warning and the rest is kept" {
  local old="$TEST_ROOT/keys/old.pub"
  two_revisions a n
  built_by "$NEWEST"
  export SUBSTITUTE_GUIX_COMMIT=$NEWEST
  echo "fake public key zero" >"$old"
  ss_live_kernel a
  ss_live_kernel b linux-thinkpad-p14s-gen1-amd-7.3.5
  SUBSTITUTE_PUBLIC_KEY=$old ss_live_kernel c
  ss_live_kernel d
  sed -i 's/^NarSize: .*/NarSize: 101/' "$SS_LIVE/$(ss_hash d).narinfo"
  ss_live_kernel f linux-thinkpad-p14s-gen1-amd-7.3.4
  ss_live_index "$(ss_hash a)" "$(ss_hash b)" "$(ss_hash c)" "$(ss_hash d)" "$(ss_hash f)"
  publishes a b f
  [[ "$stderr" == *"$(ss_hash c)"* && "$stderr" == *"$(ss_hash d)"* ]]
}

@test "CI-T428 with the live site unreachable the newest Guix's kernel is not signed or published" {
  two_revisions a n
  built_by "$NEWEST"
  export SUBSTITUTE_GUIX_COMMIT=$NEWEST
  live a:7.3.6 b:7.3.5
  export STUB_CURL_TIMEOUT=1
  ss_run
  assert_refused_unsigned
  # the site is what stops it
  ss_reset
  unset STUB_CURL_TIMEOUT
  publishes a b
}

# ------------------------------------------------- the confirmed hash (CI-T429)

@test "CI-T429 a kernel of either Guix is signed only with the confirmed hash" {
  local commit hash
  two_revisions a n
  export SUBSTITUTE_GUIX_COMMIT=$NEWEST
  for commit in "$NEWEST" "$PINNED"; do
    [[ "$commit" == "$PINNED" ]] && two_revisions n a
    echo "Guix $commit"
    ss_reset
    built_by "$commit"
    hash=$(jq -r .nar_hash "$SS_ART/kernel.json")
    for SS_CONFIRMED in none '' "sha256:$(printf '%052d' 0)"; do
      ss_run
      assert_refused_unsigned
    done
    SS_CONFIRMED=$hash
    ss_run
    ss_assert_ok
    ss_assert_site "$SS_OUT" "$NEW"
    unset SS_CONFIRMED
  done
}
