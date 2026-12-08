#!/usr/bin/env bats
# Hardening rules for the GitHub workflows (design D6) and the shape of the
# three real workflows. The rule checker lives in
# tests/fixtures/workflows/lib.bash and is proved against fixture workflows
# (good.yml plus one file per single break); CI-T62 to CI-T73 then apply it to
# .github/workflows (WF_DIR overrides the directory).

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  load ../fixtures/workflows/lib
  common_setup
  FIX="$WF_FIXTURES"
  CI="$WF_DIR/ci.yml"
  WATCH="$WF_DIR/kernel-watch.yml"
  SPIKE="$WF_DIR/build-spike.yml"
}

teardown() {
  common_teardown
}

# jq definitions: does a verify.sh step send its results under runner temp
# (step env, job env, or an inline VERIFY_RESULTS_DIR=... assignment)?
JQ_TEMP_DEFS='
  def results_under_temp($job):
    ((.env.VERIFY_RESULTS_DIR // $job.env.VERIFY_RESULTS_DIR // "" | tostring)
       | test("RUNNER_TEMP|runner\\.temp"))
    or ((.run // "") | test("VERIFY_RESULTS_DIR=[^\n]*(RUNNER_TEMP|runner\\.temp)"));
'

# A rule must reject FIXTURE, naming the fixture file in its message.
assert_rule_rejects() { # RULE FIXTURE [NAME]
  run "wf_rule_$1" "$FIX/$2.yml" ${3:+"$3"}
  [[ "$status" -ne 0 ]]
  [[ "$output" == *"${3:-$2.yml}"* ]]
}

assert_rule_accepts() { # RULE FIXTURE [NAME]
  run "wf_rule_$1" "$FIX/$2.yml" ${3:+"$3"}
  [[ "$status" -eq 0 ]]
  [[ -z "$output" ]]
}

# ---------------------------------------------------------------- the checker

@test "CI-T47 the good fixture passes every rule" {
  run wf_check_all "$FIX/good.yml"
  [[ "$status" -eq 0 ]]
  [[ -z "$output" ]]
  [[ -z "$(wf_failing_rules "$FIX/good.yml")" ]]
}

@test "CI-T47 each broken fixture breaks exactly the rule it targets" {
  local row f want got bad=0
  for row in \
    no-permissions:permissions_top \
    perm-write-all:permissions_top \
    perm-read-all:permissions_top \
    perm-contents-write:permissions_top \
    perm-top-issues-write:permissions_top \
    job-issues-write-unit:permissions_jobs \
    job-pull-requests:permissions_jobs \
    job-id-token:permissions_jobs \
    job-actions-write:permissions_jobs \
    pin-tag:actions_pinned \
    pin-branch:actions_pinned \
    pin-short-sha:actions_pinned \
    reusable-tag:actions_pinned \
    no-timeout:timeouts \
    timeout-351:timeouts \
    prt-map:no_pull_request_target \
    prt-list:no_pull_request_target \
    prt-string:no_pull_request_target \
    secret-other:secrets \
    secrets-inherit:secrets \
    secrets-bracket:secrets \
    run-git-push:no_publish \
    run-git-commit:no_publish \
    run-git-tag:no_publish \
    run-git-merge:no_publish \
    run-gh-pr-merge:no_publish \
    run-gh-release-create:no_publish \
    invalid-expression:actionlint; do
    f=${row%%:*}
    want=${row#*:}
    got=$(wf_failing_rules "$FIX/$f.yml")
    if [[ "$got" != "$want" ]]; then
      echo "$f: expected only '$want', got '$got'" >&2
      bad=1
    fi
  done
  [[ "$bad" -eq 0 ]]
}

@test "CI-T47 each broken fixture differs from the good one by a few lines only" {
  local f n
  for f in "$FIX"/*.yml; do
    [[ "$f" == "$FIX/good.yml" ]] && continue
    n=$(diff "$FIX/good.yml" "$f" | command grep -c '^[<>]' || true)
    [[ "$n" -ge 1 && "$n" -le 6 ]] || {
      echo "$f differs from good.yml by $n lines" >&2
      return 1
    }
  done
}

# ------------------------------------------------------------- permissions

@test "CI-T48 a workflow with no top-level permissions fails and names the file" {
  assert_rule_rejects permissions_top no-permissions
}

@test "CI-T49 top-level write-all fails" {
  assert_rule_rejects permissions_top perm-write-all
}

@test "CI-T49 top-level read-all fails" {
  assert_rule_rejects permissions_top perm-read-all
}

@test "CI-T49 top-level contents: write fails" {
  assert_rule_rejects permissions_top perm-contents-write
}

@test "CI-T49 top-level contents: read passes" {
  assert_rule_accepts permissions_top good
}

@test "CI-T50 top-level issues: write fails even in kernel-watch.yml" {
  assert_rule_rejects permissions_top perm-top-issues-write
  assert_rule_rejects permissions_top perm-top-issues-write kernel-watch.yml
}

@test "CI-T51 job-level issues: write on a job other than kernel-watch fails in kernel-watch.yml" {
  assert_rule_rejects permissions_jobs job-issues-write-unit kernel-watch.yml
  [[ "$output" == *unit* ]]
}

@test "CI-T51 job-level issues: write on the kernel-watch job fails outside kernel-watch.yml" {
  assert_rule_rejects permissions_jobs watch-issues-write ci.yml
}

@test "CI-T51 job-level pull-requests: write fails" {
  assert_rule_rejects permissions_jobs job-pull-requests
  assert_rule_rejects permissions_jobs job-pull-requests kernel-watch.yml
}

@test "CI-T51 job-level id-token: write fails" {
  assert_rule_rejects permissions_jobs job-id-token
  assert_rule_rejects permissions_jobs job-id-token kernel-watch.yml
}

@test "CI-T51 job-level actions: write fails" {
  assert_rule_rejects permissions_jobs job-actions-write
  assert_rule_rejects permissions_jobs job-actions-write kernel-watch.yml
}

@test "CI-T52 the kernel-watch job with contents: read and issues: write passes in kernel-watch.yml" {
  assert_rule_accepts permissions_jobs watch-issues-write kernel-watch.yml
  run wf_check_all "$FIX/watch-issues-write.yml" kernel-watch.yml
  [[ "$status" -eq 0 ]]
}

# ------------------------------------------------------------------ actions

@test "CI-T53 an action pinned by tag @v4 fails naming workflow and action" {
  assert_rule_rejects actions_pinned pin-tag
  [[ "$output" == *"actions/checkout@v4"* ]]
}

@test "CI-T53 an action pinned by branch @main fails naming workflow and action" {
  assert_rule_rejects actions_pinned pin-branch
  [[ "$output" == *"actions/checkout@main"* ]]
}

@test "CI-T53 an action pinned by a 7-hex short SHA fails naming workflow and action" {
  assert_rule_rejects actions_pinned pin-short-sha
  [[ "$output" == *"actions/checkout@11bd719"* ]]
}

@test "CI-T53 an action pinned by a full 40-hex SHA with a version comment passes" {
  assert_rule_accepts actions_pinned good
}

@test "CI-T54 a job-level reusable workflow pinned by tag fails" {
  assert_rule_rejects actions_pinned reusable-tag
  [[ "$output" == *"w.yml@v4"* ]]
}

@test "CI-T54 a job-level reusable workflow pinned as @<40hex> # v4 passes" {
  assert_rule_accepts actions_pinned reusable-sha
  run wf_check_all "$FIX/reusable-sha.yml"
  [[ "$status" -eq 0 ]]
}

# ----------------------------------------------------------------- timeouts

@test "CI-T55 a job without timeout-minutes fails naming the job" {
  assert_rule_rejects timeouts no-timeout
  [[ "$output" == *unit* ]]
}

@test "CI-T55 timeout-minutes 351 fails" {
  assert_rule_rejects timeouts timeout-351
}

@test "CI-T55 timeout-minutes 350 passes" {
  assert_rule_accepts timeouts timeout-350
}

@test "CI-T56 a non-literal timeout-minutes expression fails" {
  assert_rule_rejects timeouts timeout-expression
}

# ------------------------------------------------------ triggers and secrets

@test "CI-T57 pull_request_target as a map key fails" {
  assert_rule_rejects no_pull_request_target prt-map
}

@test "CI-T57 pull_request_target in a list fails" {
  assert_rule_rejects no_pull_request_target prt-list
}

@test "CI-T57 pull_request_target as a bare string fails" {
  assert_rule_rejects no_pull_request_target prt-string
}

@test "CI-T58 secrets.OTHER fails and names it" {
  assert_rule_rejects secrets secret-other
  [[ "$output" == *secrets.DEPLOY_KEY* ]]
}

@test "CI-T58 secrets.GITHUB_TOKEN passes" {
  command grep -q 'secrets\.GITHUB_TOKEN' "$FIX/good.yml"
  assert_rule_accepts secrets good
}

@test "CI-T58 secrets: inherit fails" {
  assert_rule_rejects secrets secrets-inherit
}

@test "CI-T58 indexing secrets with brackets fails" {
  assert_rule_rejects secrets secrets-bracket
}

# ------------------------------------------------------- run: step contents

@test "CI-T59 git push in a run step fails" {
  assert_rule_rejects no_publish run-git-push
}

@test "CI-T59 git commit in a run step fails" {
  assert_rule_rejects no_publish run-git-commit
}

@test "CI-T59 git tag in a run step fails" {
  assert_rule_rejects no_publish run-git-tag
}

@test "CI-T59 git merge in a run step fails" {
  assert_rule_rejects no_publish run-git-merge
}

@test "CI-T59 gh pr merge in a run step fails" {
  assert_rule_rejects no_publish run-gh-pr-merge
}

@test "CI-T59 gh release create in a run step fails" {
  assert_rule_rejects no_publish run-gh-release-create
}

@test "CI-T59 git fetch and git branch keyring origin/keyring pass" {
  command grep -q 'git fetch' "$FIX/good.yml"
  command grep -q 'git branch keyring origin/keyring' "$FIX/good.yml"
  assert_rule_accepts no_publish good
}

# ---------------------------------------------------------------- actionlint

@test "CI-T60 a workflow with an invalid expression fails actionlint" {
  assert_rule_rejects actionlint invalid-expression
}

@test "CI-T60 the good fixture is clean under actionlint" {
  assert_rule_accepts actionlint good
}

@test "CI-T61 actionlint from the manifest is 1.7.7 or newer" {
  local v
  v=$(actionlint -version | head -n 1)
  [[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
  [[ "$(printf '%s\n1.7.7\n' "$v" | sort -V | head -n 1)" == "1.7.7" ]]
}

# ------------------------------------------------------ the real workflows

@test "CI-T62 .github/workflows has ci.yml, kernel-watch.yml and build-spike.yml" {
  wf_need "$CI"
  wf_need "$WATCH"
  wf_need "$SPIKE"
}

@test "CI-T62 every hardening rule passes on each real workflow" {
  local f bad=0
  wf_need "$CI"
  wf_need "$WATCH"
  wf_need "$SPIKE"
  for f in "$CI" "$WATCH" "$SPIKE"; do
    wf_check_all "$f" >&2 || bad=1
  done
  [[ "$bad" -eq 0 ]]
}

@test "CI-T62 actionlint is clean on the real workflows" {
  wf_need "$CI"
  wf_need "$WATCH"
  wf_need "$SPIKE"
  run actionlint "$CI" "$WATCH" "$SPIKE"
  [[ "$status" -eq 0 ]]
}

@test "CI-T63 ci.yml triggers exactly on pull_request and push to master" {
  wf_need "$CI"
  [[ "$(wf_triggers "$CI" | sort | tr '\n' ' ')" == "pull_request push " ]]
  [[ "$(wf_jq "$CI" -c '.on.pull_request.branches')" == '["master"]' ]]
  [[ "$(wf_jq "$CI" -c '.on.push.branches')" == '["master"]' ]]
}

@test "CI-T63 ci.yml triggers have no paths filters and keep synchronize" {
  wf_need "$CI"
  [[ "$(wf_jq "$CI" '[.on.pull_request, .on.push | objects | keys[]
                      | select(. == "paths" or . == "paths-ignore")] | length')" == 0 ]]
  [[ "$(wf_jq "$CI" '.on.pull_request.types // ["synchronize"] | index("synchronize") != null')" == true ]]
}

@test "CI-T64 ci.yml has the jobs authenticate, unit, integration and slow" {
  wf_need "$CI"
  [[ "$(wf_jq "$CI" '[.jobs | keys[] | select(. == "authenticate" or . == "unit" or . == "integration" or . == "slow")] | sort | join(" ")')" \
    == "authenticate integration slow unit" ]]
}

@test "CI-T64 unit, integration and slow need authenticate" {
  wf_need "$CI"
  local j
  for j in unit integration slow; do
    [[ "$(wf_jq "$CI" --arg j "$j" '.jobs[$j].needs | if type == "array" then . else [.] end | index("authenticate") != null')" == true ]]
  done
}

@test "CI-T64 no job gates on always(), failure() or !cancelled()" {
  wf_need "$CI"
  [[ "$(wf_jq "$CI" '[.jobs[] | .if // "" | tostring | select(test("always\\(\\)|failure\\(\\)|!\\s*cancelled\\(\\)"))] | length')" == 0 ]]
}

@test "CI-T65 unit, integration and slow each run verify.sh for their own stage only" {
  wf_need "$CI"
  local j runs
  for j in unit integration slow; do
    runs=$(wf_jq "$CI" --arg j "$j" '.jobs[$j].steps[]?.run // empty')
    command grep -qE "scripts/verify\.sh[[:space:]]+--from[[:space:]]+$j[[:space:]]+--to[[:space:]]+$j([[:space:]]|\$)" <<<"$runs"
    [[ "$(command grep -cE 'verify\.sh' <<<"$runs")" -eq 1 ]]
  done
}

@test "CI-T65 the stage jobs mention no build or VM stage, guix system, guix build, run-level or qemu" {
  wf_need "$CI"
  local j runs
  for j in unit integration slow; do
    runs=$(wf_jq "$CI" --arg j "$j" '.jobs[$j].steps[]?.run // empty')
    ! command grep -qE '(^|[^[:alnum:]_-])(post-build|system-build|vm-a|vm-b)([^[:alnum:]_-]|$)|--(from|to)[[:space:]]+build|guix[[:space:]]+(system|build)|run-level-|qemu' <<<"$runs"
  done
}

@test "CI-T66 every verify.sh step sets VERIFY_RESULTS_DIR under runner temp" {
  wf_need "$CI"
  [[ "$(wf_jq "$CI" "$JQ_TEMP_DEFS"'
    [.jobs[] | . as $job | .steps[]? | select((.run // "") | test("verify\\.sh"))] | length')" -ge 3 ]]
  [[ "$(wf_jq "$CI" "$JQ_TEMP_DEFS"'
    [.jobs[] | . as $job | .steps[]? | select((.run // "") | test("verify\\.sh"))
     | select(results_under_temp($job) | not)] | length')" == 0 ]]
}

@test "CI-T66 each job running verify.sh uploads the results from runner temp even on failure" {
  wf_need "$CI"
  local j
  for j in unit integration slow; do
    [[ "$(wf_jq "$CI" --arg j "$j" '
      [.jobs[$j].steps[]? | select((.uses // "") | startswith("actions/upload-artifact@"))
       | select((.with.path // "") | test("RUNNER_TEMP|runner\\.temp"))
       | select((.if // "" | tostring) | test("always\\(\\)|!\\s*cancelled\\(\\)"))] | length')" -ge 1 ]]
  done
}

@test "CI-T67 every checkout in ci.yml uses the pull request head sha with a github.sha fallback" {
  wf_need "$CI"
  [[ "$(wf_jq "$CI" '[.jobs[].steps[]? | select((.uses // "") | startswith("actions/checkout@"))] | length')" -ge 4 ]]
  [[ "$(wf_jq "$CI" '
    [.jobs[].steps[]? | select((.uses // "") | startswith("actions/checkout@"))
     | select((.with.ref // "" | tostring) | (contains("github.event.pull_request.head.sha") and contains("github.sha")) | not)]
    | length')" == 0 ]]
}

@test "CI-T67 the authenticate job checks out the full history and runs authenticate-channel.sh" {
  wf_need "$CI"
  [[ "$(wf_jq "$CI" '
    [.jobs.authenticate.steps[]? | select((.uses // "") | startswith("actions/checkout@"))
     | select((.with["fetch-depth"] | tostring) == "0")] | length')" -ge 1 ]]
  [[ "$(wf_jq "$CI" '[.jobs.authenticate.steps[]? | select((.run // "") | test("scripts/authenticate-channel\\.sh"))] | length')" -ge 1 ]]
}

@test "CI-T68 every ci.yml job runs ci/setup-guix.sh before any step that needs guix" {
  wf_need "$CI"
  [[ "$(wf_jq "$CI" '
    [.jobs | to_entries[] | .key as $j | .value.steps as $s
     | ([$s | to_entries[] | select((.value.run // "") | test("ci/setup-guix\\.sh")) | .key] | min) as $setup
     | ([$s | to_entries[] | select((.value.run // "") | test("(^|[\\s;&|(])guix\\s|verify\\.sh|authenticate-channel\\.sh")) | .key] | min) as $need
     | select($setup == null or ($need != null and $need <= $setup))
     | $j] | length')" == 0 ]]
  [[ "$(wf_jq "$CI" '.jobs | length')" -ge 4 ]]
}

@test "CI-T69 ci.yml cancels superseded runs of the same pull request or ref" {
  wf_need "$CI"
  [[ "$(wf_jq "$CI" '.concurrency.group // "" | test("github\\.event\\.pull_request\\.number|github\\.ref")')" == true ]]
  [[ "$(wf_jq "$CI" '.concurrency["cancel-in-progress"] | . != null and . != false')" == true ]]
}

@test "CI-T70 kernel-watch.yml triggers exactly on schedule and workflow_dispatch" {
  wf_need "$WATCH"
  [[ "$(wf_triggers "$WATCH" | sort | tr '\n' ' ')" == "schedule workflow_dispatch " ]]
  [[ "$(wf_jq "$WATCH" '.on.schedule | length > 0 and all(.[]; (.cron | type) == "string" and (.cron | length) > 0)')" == true ]]
}

@test "CI-T70 kernel-watch.yml runs scripts/kernel-watch.sh" {
  wf_need "$WATCH"
  [[ "$(wf_jq "$WATCH" '[.jobs[].steps[]? | select((.run // "") | test("scripts/kernel-watch\\.sh"))] | length')" -ge 1 ]]
}

@test "CI-T70 kernel-watch.yml passes GH_TOKEN from the workflow token, checks out master and skips Guix" {
  wf_need "$WATCH"
  [[ "$(wf_jq "$WATCH" '
    [.. | objects | .GH_TOKEN? // empty | tostring
     | select(test("github\\.token|secrets\\.GITHUB_TOKEN"))] | length')" -ge 1 ]]
  [[ "$(wf_jq "$WATCH" '[.jobs[].steps[]? | select((.uses // "") | startswith("actions/checkout@"))
                         | select(.with.ref == "master")] | length')" -ge 1 ]]
  ! command grep -q 'setup-guix' "$WATCH"
}

@test "CI-T71 build-spike.yml triggers only on workflow_dispatch" {
  wf_need "$SPIKE"
  [[ "$(wf_triggers "$SPIKE" | tr '\n' ' ')" == "workflow_dispatch " ]]
}

@test "CI-T72 the spike runs verify.sh from build to post-build with results outside the checkout" {
  wf_need "$SPIKE"
  [[ "$(wf_jq "$SPIKE" "$JQ_TEMP_DEFS"'
    [.jobs[] | . as $job | .steps[]?
     | select((.run // "") | test("scripts/verify\\.sh\\s+--from\\s+build\\s+--to\\s+post-build"))
     | select(results_under_temp($job))] | length')" -ge 1 ]]
}

@test "CI-T72 the spike uploads its results with if: always()" {
  wf_need "$SPIKE"
  [[ "$(wf_jq "$SPIKE" '
    [.jobs[].steps[]? | select((.uses // "") | startswith("actions/upload-artifact@"))
     | select((.if // "" | tostring) | test("always\\(\\)"))] | length')" -ge 1 ]]
}

@test "CI-T72 the spike records machine facts before and after, checks /dev/kvm and times the build" {
  wf_need "$SPIKE"
  local runs
  runs=$(wf_jq "$SPIKE" '.jobs[].steps[]?.run // empty')
  command grep -qE '(^|[^[:alnum:]_-])nproc([^[:alnum:]_-]|$)' <<<"$runs"
  command grep -q '/proc/cpuinfo' <<<"$runs"
  command grep -qE '(^|[^[:alnum:]_-])free([^[:alnum:]_-]|$)' <<<"$runs"
  [[ "$(command grep -cE '(^|[^[:alnum:]_-])df([^[:alnum:]_-]|$)' <<<"$runs")" -ge 2 ]]
  command grep -q '/dev/kvm' <<<"$runs"
  command grep -q '/usr/bin/time -v' <<<"$runs"
}

@test "CI-T72 the spike installs Guix with ci/setup-guix.sh" {
  wf_need "$SPIKE"
  [[ "$(wf_jq "$SPIKE" '[.jobs[].steps[]? | select((.run // "") | test("ci/setup-guix\\.sh"))] | length')" -ge 1 ]]
}

@test "CI-T73 the spike build step has a timeout-minutes lower than its job's" {
  wf_need "$SPIKE"
  [[ "$(wf_jq "$SPIKE" '
    [.jobs[] | .["timeout-minutes"] as $jt | .steps[]?
     | select((.run // "") | test("scripts/verify\\.sh\\s+--from\\s+build"))
     | select((.["timeout-minutes"] | type) == "number" and ($jt | type) == "number"
              and .["timeout-minutes"] < $jt)] | length')" -ge 1 ]]
}
