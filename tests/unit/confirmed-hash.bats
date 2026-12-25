#!/usr/bin/env bats
# scripts/make-substitute-site.sh signs only the kernel whose hash another job
# confirmed, given in SUBSTITUTE_CONFIRMED_HASH.
# Fixtures: tests/fixtures/substitute-site/; SS_CONFIRMED sets the variable
# ("none" leaves it unset).

# Variables and output from "run" are per test in bats.
# SC2034: SS_CONFIRMED is read by the fixture.
# shellcheck disable=SC2030,SC2031,SC2034,SC2154

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  load ../fixtures/substitute-site/common
  load ../fixtures/substitute-site/unit
  common_setup
  ss_setup
  unset SS_CONFIRMED SUBSTITUTE_CONFIRMED_HASH
  ss_artifact n
  GOOD=$(jq -r .nar_hash "$SS_ART/kernel.json")
  OTHER="sha256:$(printf '%052d' 0 | tr 0 2)"
}

teardown() {
  common_teardown
}

# assert_refused_unsigned: refused before the signer was called, nothing
# written.
assert_refused_unsigned() {
  ss_assert_refused "$SS_OUT"
  [[ "$(ss_signed)" -eq 0 ]] || {
    echo "the signer was called" >&2
    return 1
  }
}

@test "CI-T255 a kernel with the confirmed hash is signed" {
  SS_CONFIRMED=$GOOD
  ss_run
  ss_assert_ok
  ss_assert_site "$SS_OUT" "$(ss_hash n)"
  [[ "$(ss_signed)" -eq 1 ]]
}

@test "CI-T256 a kernel with another hash than the confirmed one is never signed, and both are named" {
  SS_CONFIRMED=$OTHER
  ss_run
  assert_refused_unsigned
  [[ "$stderr" == *"$GOOD"* && "$stderr" == *"$OTHER"* ]]
}

@test "CI-T257 without the confirmed hash nothing is signed" {
  SS_CONFIRMED=none
  ss_run
  assert_refused_unsigned
}

@test "CI-T257 an empty, malformed or multi-line confirmed hash signs nothing" {
  local value
  for value in '' sha256: "${GOOD#sha256:}" "md5:${GOOD#sha256:}" "${GOOD%?}" \
    "${GOOD}1" "${GOOD^^}" " $GOOD" "$GOOD " "sha256:.*" \
    "$GOOD"$'\n'"$GOOD" "$GOOD"$'\n'"$OTHER" "$OTHER"$'\n'"$GOOD" \
    "$GOOD"$'\n'"nar_hash=$OTHER"; do
    echo "SUBSTITUTE_CONFIRMED_HASH: $value"
    ss_reset
    SS_CONFIRMED=$value
    ss_run
    assert_refused_unsigned
  done
}
