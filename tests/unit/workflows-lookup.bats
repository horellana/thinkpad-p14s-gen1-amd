#!/usr/bin/env bats
# The `actions: read` exception of the workflow rules: only the jobs that look
# up earlier runs may have it. Variants are derived from lookup/good.yml.

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  load ../fixtures/workflows/lib
  common_setup
  GOOD="$WF_FIXTURES/lookup/good.yml"
}

teardown() {
  common_teardown
}

# variant FILE JOB [YQ_EXPRESSION]: good.yml as FILE with its job renamed to
# JOB, then changed by the expression. Prints the path.
variant() {
  local out="$BATS_TEST_TMPDIR/$1"
  J="$2" yq '.jobs = {strenv(J): .jobs.authenticate}' "$GOOD" |
    yq "${3:-.}" >"$out"
  echo "$out"
}

@test "CI-T280 the jobs that look up runs may read actions" {
  local f
  f=$(variant ci.yml authenticate)
  wf_rule_permissions_jobs "$f"
  wf_check_all "$f"
  f=$(variant kernel-build.yml confirm)
  wf_rule_permissions_jobs "$f"
  wf_check_all "$f"
}

@test "CI-T281 no other job may read actions" {
  local row file job f
  for row in kernel-build.yml:authenticate ci.yml:confirm \
    kernel-build.yml:build kernel-build.yml:publish ci.yml:unit \
    ci.yml:integration ci.yml:slow kernel-update.yml:plan kernel-update.yml:confirm \
    kernel-update.yml:publish kernel-update.yml:report kernel-update.yml:advance \
    other.yml:authenticate other.yml:confirm; do
    file=${row%%:*} job=${row#*:}
    f=$(variant "$file" "$job")
    run ! wf_rule_permissions_jobs "$f"
    [[ "$output" == *"$file"*"job $job: permissions grant actions: read"* ]]
  done
}

@test "CI-T282 the jobs that look up runs get nothing else" {
  local row file job perm f
  for row in ci.yml:authenticate kernel-build.yml:confirm; do
    file=${row%%:*} job=${row#*:}
    for perm in actions contents pages id-token issues; do
      f=$(variant "$file" "$job" ".jobs[].permissions[\"$perm\"] = \"write\"")
      run ! wf_rule_permissions_jobs "$f"
      [[ "$output" == *"job $job: permissions grant $perm: write"* ]]
    done
  done
}

@test "CI-T283 no workflow reads actions at the top level" {
  local row f
  for row in ci.yml:authenticate kernel-build.yml:confirm; do
    f=$(variant "${row%%:*}" "${row#*:}" '.permissions.actions = "read"')
    run ! wf_rule_permissions_top "$f"
    [[ "$output" == *"top-level permissions grant actions: read"* ]]
  done
}
