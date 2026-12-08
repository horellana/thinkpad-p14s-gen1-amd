#!/usr/bin/env bats
# scripts/verify.sh as CI calls it: a single stage (--from S --to S) with the
# results directory outside the repository (VERIFY_RESULTS_DIR). Stub stage
# executables stand in for the real stages.

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  load ../fixtures/verify/lib
  common_setup
  use_stubs
  vf_make_stages
  VF_REPO="$TEST_ROOT/repo"
  copy_repo_tree "$VF_REPO" scripts docs/results
  mkdir -p "$VF_REPO/docs/results"
  export VF_REPO
}

teardown() {
  common_teardown
}

@test "CI-T74 a failing unit stage run alone exits 1 and writes one 'unit fail' row outside the repo" {
  echo 1 >"$VF_STAGES_DIR/unit.fail"
  vf_run --from unit --to unit
  [[ "$status" -eq 1 ]]
  [[ "${stderr_lines[-1]}" == "verify: FAILED at stage unit" ]]
  [[ "$(vf_ran)" == "unit" ]]
  local tsv rows
  tsv=$(vf_tsv "$TEST_ROOT/results")
  [[ "$tsv" == "$TEST_ROOT/results/"* ]]
  rows=$(tail -n +2 "$tsv")
  [[ "$(wc -l <<<"$rows")" -eq 1 ]]
  [[ "$rows" =~ ^unit$'\t'fail$'\t'[0-9]+$'\t' ]]
}

@test "CI-T75 a failing single-stage run leaves the repository copy's docs/results unchanged" {
  local before after
  before=$(tree_checksum "$VF_REPO")
  echo 1 >"$VF_STAGES_DIR/unit.fail"
  vf_run --from unit --to unit
  [[ "$status" -eq 1 ]]
  after=$(tree_checksum "$VF_REPO")
  [[ "$before" == "$after" ]]
}
