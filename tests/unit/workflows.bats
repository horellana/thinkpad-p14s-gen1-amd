#!/usr/bin/env bats
# Hardening rules for the GitHub workflows (design D6) and the shape of the
# real workflows. The rule checker lives in
# tests/fixtures/workflows/lib.bash and is proved against fixture workflows
# (good.yml plus one file per single break, publish/ for the kernel publish
# job and update/ for the kernel update); CI-T167 and CI-T63 to CI-T180 then
# apply it to
# .github/workflows (WF_DIR overrides the directory).

# The jq programs are single-quoted on purpose; bats runs each test in a subshell.
# shellcheck disable=SC2016,SC2030,SC2031

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  load ../fixtures/workflows/lib
  common_setup
  FIX="$WF_FIXTURES"
  CI="$WF_DIR/ci.yml"
  UPDATE="$WF_DIR/kernel-update.yml"
  SPIKE="$WF_DIR/build-spike.yml"
  KBUILD="$WF_DIR/kernel-build.yml"
  PUB="$FIX/publish"
  UPD="$FIX/update/good.yml"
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

@test "CI-T50 top-level issues: write fails even in kernel-update.yml" {
  assert_rule_rejects permissions_top perm-top-issues-write
  assert_rule_rejects permissions_top perm-top-issues-write kernel-update.yml
}

@test "CI-T51 job-level issues: write on a job other than report fails in kernel-update.yml" {
  assert_rule_rejects permissions_jobs job-issues-write-unit kernel-update.yml
  [[ "$output" == *unit* ]]
}

@test "CI-T51 job-level issues: write on the report job fails outside kernel-update.yml" {
  assert_rule_rejects permissions_jobs report-issues-write ci.yml
  assert_rule_rejects permissions_jobs report-issues-write kernel-build.yml
  assert_rule_rejects permissions_jobs report-issues-write build-spike.yml
}

@test "CI-T51 job-level pull-requests: write fails" {
  assert_rule_rejects permissions_jobs job-pull-requests
  assert_rule_rejects permissions_jobs job-pull-requests kernel-update.yml
}

@test "CI-T51 job-level id-token: write fails" {
  assert_rule_rejects permissions_jobs job-id-token
  assert_rule_rejects permissions_jobs job-id-token kernel-update.yml
}

@test "CI-T51 job-level actions: write fails" {
  assert_rule_rejects permissions_jobs job-actions-write
  assert_rule_rejects permissions_jobs job-actions-write kernel-update.yml
}

@test "CI-T52 the report job with contents: read and issues: write passes in kernel-update.yml" {
  assert_rule_accepts permissions_jobs report-issues-write kernel-update.yml
  run wf_check_all "$FIX/report-issues-write.yml" kernel-update.yml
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

@test "CI-T167 .github/workflows has ci.yml, kernel-update.yml, build-spike.yml and kernel-build.yml" {
  wf_need "$CI"
  wf_need "$UPDATE"
  wf_need "$SPIKE"
  wf_need "$KBUILD"
}

@test "CI-T167 every hardening rule passes on every workflow in .github/workflows" {
  wf_check_dir "$WF_DIR"
}

@test "CI-T167 a workflow nobody listed, .yml or .yaml, is still checked" {
  local d="$TEST_ROOT/workflows" f ext
  mkdir -p "$d"
  for f in ci kernel-update build-spike kernel-build; do
    cp "$FIX/good.yml" "$d/$f.yml"
  done
  run wf_check_dir "$d"
  [[ "$status" -eq 0 ]]
  for ext in yml yaml; do
    cp "$FIX/secret-other.yml" "$d/later.$ext"
    run wf_check_dir "$d"
    [[ "$status" -ne 0 ]]
    [[ "$output" == *"later.$ext"* ]]
    rm "$d/later.$ext"
  done
}

@test "CI-T167 actionlint is clean on every workflow in .github/workflows" {
  wf_need "$CI"
  wf_need "$UPDATE"
  wf_need "$SPIKE"
  wf_need "$KBUILD"
  local files=() f
  while IFS= read -r f; do files+=("$f"); done < <(wf_real "$WF_DIR")
  run actionlint "${files[@]}"
  echo "$output"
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
    command grep -qE "scripts/verify\.sh[[:space:]]+--from[[:space:]]+${j}[[:space:]]+--to[[:space:]]+${j}([[:space:]]|\$)" <<<"$runs"
    [[ "$(command grep -cE 'verify\.sh' <<<"$runs")" -eq 1 ]]
  done
}

@test "CI-T65 the stage jobs mention no build or VM stage, guix system, guix build, run-level or qemu" {
  wf_need "$CI"
  local j runs
  for j in unit integration slow; do
    runs=$(wf_jq "$CI" --arg j "$j" '.jobs[$j].steps[]?.run // empty')
    run ! command grep -qE '(^|[^[:alnum:]_-])(post-build|system-build|vm-a|vm-b)([^[:alnum:]_-]|$)|--(from|to)[[:space:]]+build|guix[[:space:]]+(system|build)|run-level-|qemu' <<<"$runs"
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

# ----------------------------------------- the publish exception of the checker

@test "CI-T160 the good publish fixture passes every rule as kernel-build.yml" {
  run wf_check_all "$PUB/good.yml" kernel-build.yml
  echo "$output"
  [[ "$status" -eq 0 ]]
  [[ -z "$output" ]]
}

@test "CI-T161 the publish exceptions do not apply to the same file named ci.yml" {
  [[ "$(wf_failing_rules "$PUB/good.yml" ci.yml)" == "permissions_jobs secrets environment" ]]
  run wf_check_all "$PUB/good.yml" ci.yml
  [[ "$status" -ne 0 ]]
  [[ "$output" == *ci.yml* ]]
}

@test "CI-T161 the publish exceptions do not apply to a job with another name" {
  [[ "$(wf_failing_rules "$PUB/job-renamed.yml" kernel-build.yml)" == "permissions_jobs secrets environment" ]]
  run wf_check_all "$PUB/job-renamed.yml" kernel-build.yml
  [[ "$output" == *kernel-build.yml* ]]
  [[ "$output" == *release* ]]
}

# A publish fixture, read as kernel-build.yml, breaks RULE and only RULE.
assert_publish_breaks() { # RULE FIXTURE...
  local rule=$1 f got bad=0
  shift
  for f in "$@"; do
    [[ -f "$PUB/$f.yml" ]] || { echo "missing fixture $f" >&2; return 1; }
    got=$(wf_failing_rules "$PUB/$f.yml" kernel-build.yml)
    [[ "$got" == "$rule" ]] || { echo "$f: expected only '$rule', got '$got'" >&2; bad=1; }
    run "wf_rule_$rule" "$PUB/$f.yml" kernel-build.yml
    [[ "$status" -ne 0 && "$output" == *kernel-build.yml* ]] ||
      { echo "$f: $rule does not reject it, naming the workflow" >&2; bad=1; }
  done
  [[ "$bad" -eq 0 ]]
}

@test "CI-T162 the publish job may not write contents, issues or packages" {
  assert_publish_breaks permissions_jobs perm-contents-write perm-issues-write perm-packages-write
}

@test "CI-T162 the build job may not have pages: write or id-token: write" {
  assert_publish_breaks permissions_jobs build-pages build-id-token
}

@test "CI-T162 the top level may not grant pages: write or id-token: write" {
  assert_publish_breaks permissions_top top-pages top-id-token
}

@test "CI-T163 the signing key is refused in the build job, a workflow or job env, an action input or a run script" {
  assert_publish_breaks secrets key-in-build key-workflow-env key-job-env \
    key-action-with key-run-inline
}

@test "CI-T163 the signing key is refused in a second step of the publish job" {
  assert_publish_breaks secrets key-second-step
}

@test "CI-T163 any other secret is refused in the publish job" {
  assert_publish_breaks secrets secret-other
  run wf_rule_secrets "$PUB/secret-other.yml" kernel-build.yml
  [[ "$output" == *DEPLOY_KEY* ]]
}

@test "CI-T164 bracket indexing and secrets: inherit are refused, in the publish workflow too" {
  assert_publish_breaks secrets disguise-bracket disguise-inherit
  assert_rule_rejects secrets secrets-bracket
  assert_rule_rejects secrets secrets-inherit
}

@test "CI-T164 toJSON(secrets) is refused in any workflow" {
  assert_publish_breaks secrets disguise-tojson
  assert_rule_rejects secrets secrets-tojson
  [[ "$(wf_failing_rules "$FIX/secrets-tojson.yml")" == secrets ]]
}

@test "CI-T164 SECRETS.X in capitals is refused in any workflow" {
  assert_publish_breaks secrets disguise-uppercase
  assert_rule_rejects secrets secrets-uppercase
  [[ "$(wf_failing_rules "$FIX/secrets-uppercase.yml")" == secrets ]]
}

@test "CI-T165 an environment is refused on any job but publish" {
  assert_publish_breaks environment env-on-build
  run wf_rule_environment "$PUB/env-on-build.yml" kernel-build.yml
  [[ "$output" == *build:* || "$output" == *"job build"* ]]
}

@test "CI-T165 the publish job may use no environment but substitutes" {
  assert_publish_breaks environment env-other-name env-name-other
}

@test "CI-T165 the publish job may name substitutes as a string or with name:" {
  assert_rule_accepts environment publish/good kernel-build.yml
  run wf_check_all "$PUB/env-name-form.yml" kernel-build.yml
  [[ "$status" -eq 0 ]]
  [[ -z "$output" ]]
}

@test "CI-T165 the publish job may not use the signing key without the environment" {
  assert_publish_breaks environment env-missing
}

@test "CI-T166 each publish fixture differs from the good one by a few lines only" {
  local f n count=0
  for f in "$PUB"/*.yml; do
    [[ "$f" == "$PUB/good.yml" ]] && continue
    n=$(diff "$PUB/good.yml" "$f" | command grep -c '^[<>]' || true)
    [[ "$n" -ge 1 && "$n" -le 6 ]] || {
      echo "$f differs from good.yml by $n lines" >&2
      return 1
    }
    count=$((count + 1))
  done
  [[ "$count" -ge 20 ]]
}

@test "CI-T166 each broken publish fixture breaks only the rule it targets" {
  local row f want got bad=0 rows=(
    job-renamed:"permissions_jobs secrets environment"
    perm-contents-write:permissions_jobs
    perm-issues-write:permissions_jobs
    perm-packages-write:permissions_jobs
    build-pages:permissions_jobs
    build-id-token:permissions_jobs
    top-pages:permissions_top
    top-id-token:permissions_top
    key-in-build:secrets
    key-workflow-env:secrets
    key-job-env:secrets
    key-action-with:secrets
    key-run-inline:secrets
    key-second-step:secrets
    secret-other:secrets
    disguise-bracket:secrets
    disguise-uppercase:secrets
    disguise-tojson:secrets
    disguise-inherit:secrets
    env-on-build:environment
    env-other-name:environment
    env-name-other:environment
    env-missing:environment
  )
  for row in "${rows[@]}"; do
    f=${row%%:*}
    want=${row#*:}
    got=$(wf_failing_rules "$PUB/$f.yml" kernel-build.yml)
    [[ "$got" == "$want" ]] || { echo "$f: expected only '$want', got '$got'" >&2; bad=1; }
  done
  [[ "$bad" -eq 0 ]]
  # every fixture is listed here, except the two that pass
  [[ "$(find "$PUB" -name '*.yml' | wc -l)" -eq $((${#rows[@]} + 2)) ]]
}

# ------------------------------------ the exceptions of the kernel update

# Changed copies of update/good.yml, read as NAME. CHANGE is a yq expression.
update_variant() { # NAME CHANGE
  local out="$TEST_ROOT/variant.yml"
  yq "$2" "$UPD" >"$out" || return 1
  if [[ "$2" != . ]] && cmp -s <(yq '.' "$UPD") "$out"; then
    echo "the change changes nothing: $2" >&2
    return 1
  fi
  echo "$out"
}

# update_breaks RULE CHANGE...: each changed copy, read as kernel-update.yml,
# breaks RULE (and the rule names the workflow).
update_breaks() {
  local rule=$1 change f bad=0
  shift
  for change in "$@"; do
    f=$(update_variant kernel-update.yml "$change") || return 1
    run "wf_rule_$rule" "$f" kernel-update.yml
    [[ "$status" -eq 1 && "$output" == *kernel-update.yml* ]] ||
      { echo "$rule accepts: $change" >&2; bad=1; }
  done
  [[ "$bad" -eq 0 ]]
}

BOT_KEY='"${{ secrets.KERNEL_UPDATE_SIGNING_KEY }}"'
SITE_KEY='"${{ secrets.SUBSTITUTE_SIGNING_KEY }}"'

@test "CI-T400 the good kernel-update fixture passes every rule as kernel-update.yml" {
  run wf_check_all "$UPD" kernel-update.yml
  echo "$output"
  [[ "$status" -eq 0 && -z "$output" ]]
}

@test "CI-T400 the exceptions of the kernel update apply to no other workflow" {
  local name
  for name in ci.yml kernel-build.yml build-spike.yml other.yml; do
    run wf_rule_permissions_jobs "$UPD" "$name"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"job plan: permissions grant issues: read"* ]]
    [[ "$output" == *"job report: permissions grant issues: write"* ]]
    [[ "$output" == *"job advance: permissions grant contents: write"* ]]
    run wf_rule_secrets "$UPD" "$name"
    [[ "$status" -eq 1 && "$output" == *KERNEL_UPDATE_SIGNING_KEY* ]]
    run wf_rule_environment "$UPD" "$name"
    [[ "$status" -eq 1 && "$output" == *"job commit:"* ]]
    run wf_rule_no_publish "$UPD" "$name"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *commit-kernel-update* && "$output" == *advance-channel* ]]
  done
}

@test "CI-T400 contents: write, issues: write and issues: read each belong to one job only" {
  update_breaks permissions_jobs \
    '.jobs.plan.permissions.contents = "write"' \
    '.jobs.publish.permissions.contents = "write"' \
    '.jobs.report.permissions.contents = "write"' \
    '.jobs.commit.permissions.contents = "write"' \
    '.jobs.advance.permissions.issues = "write"' \
    '.jobs.plan.permissions.issues = "write"' \
    '.jobs.commit.permissions.issues = "read"' \
    '.jobs.advance.permissions.pages = "write"' \
    '.jobs.advance.permissions.id-token = "write"' \
    '.jobs.advance.permissions.actions = "write"' \
    '.jobs.plan.permissions.actions = "read"' \
    '.jobs.report.permissions.pull-requests = "write"' \
    '.jobs.advance.permissions = "write-all"'
  update_breaks permissions_top \
    '.permissions.contents = "write"' \
    '.permissions.issues = "read"'
}

@test "CI-T400 each signing key is allowed in one step of its own job only" {
  update_breaks secrets \
    ".jobs.plan.steps[0].env.K = $BOT_KEY" \
    ".jobs.publish.steps[0].env.K = $BOT_KEY" \
    ".jobs.advance.steps[0].env.K = $BOT_KEY" \
    ".jobs.report.steps[0].env.K = $BOT_KEY" \
    ".jobs.commit.steps[0].env.K = $SITE_KEY" \
    ".jobs.advance.steps[0].env.K = $SITE_KEY" \
    ".jobs.commit.steps += [{\"run\": \"true\", \"env\": {\"K\": $BOT_KEY}}]" \
    ".jobs.publish.steps += [{\"run\": \"true\", \"env\": {\"K\": $SITE_KEY}}]" \
    ".jobs.commit.env.K = $BOT_KEY" \
    ".env.K = $BOT_KEY" \
    '.jobs.commit.steps[0].run = "echo ${{ secrets.KERNEL_UPDATE_SIGNING_KEY }}"' \
    '.jobs.commit.steps[0].with.k = "${{ secrets.KERNEL_UPDATE_SIGNING_KEY }}"' \
    '.jobs.commit.steps[0].env.K = "x${{ secrets.KERNEL_UPDATE_SIGNING_KEY }}"' \
    '.jobs.commit.steps[0].env.K = "${{ secrets.DEPLOY_KEY }}"' \
    '.jobs.commit.steps[0].env.K = "${{ toJSON(secrets) }}"' \
    '.jobs.commit.secrets = "inherit"'
}

@test "CI-T400 each signing key needs its own environment, and no other job has one" {
  update_breaks environment \
    'del(.jobs.commit.environment)' \
    'del(.jobs.publish.environment)' \
    '.jobs.commit.environment = "substitutes"' \
    '.jobs.publish.environment = "channel-updates"' \
    '.jobs.plan.environment = "channel-updates"' \
    '.jobs.advance.environment = "channel-updates"' \
    '.jobs.report.environment = "substitutes"' \
    '.jobs.commit.environment = {"name": "other"}'
  local f
  f=$(update_variant kernel-update.yml '.jobs.commit.environment = {"name": "channel-updates"}')
  run wf_rule_environment "$f" kernel-update.yml
  [[ "$status" -eq 0 ]]
}

@test "CI-T401 the signing and pushing scripts are refused outside their own job" {
  update_breaks no_publish \
    '.jobs.plan.steps[0].run = "scripts/commit-kernel-update.sh a b c d"' \
    '.jobs.advance.steps[0].run = "scripts/commit-kernel-update.sh a b c d"' \
    '.jobs.publish.steps[0].run = "scripts/advance-channel.sh a b origin"' \
    '.jobs.commit.steps[0].run = "scripts/advance-channel.sh a b origin"' \
    '.jobs.report.steps[0].run = "true\nbash scripts/advance-channel.sh a b origin"' \
    '.jobs.advance.steps[0].run = "git push origin HEAD:master"'
}

# Every job of every real workflow, given each thing that only some jobs may
# have, is refused unless it is exactly the job that may have it.
@test "CI-T400 no job of a real workflow can gain a permission or a key that is not its own" {
  local f file job grant out="$TEST_ROOT/injected.yml" bad=0 jobs=0
  wf_need "$UPDATE"
  local may=" ci.yml:authenticate:actions=read kernel-build.yml:confirm:actions=read"
  may+=" kernel-build.yml:publish:pages=write kernel-build.yml:publish:id-token=write"
  may+=" kernel-update.yml:publish:pages=write kernel-update.yml:publish:id-token=write"
  may+=" kernel-newest-guix.yml:publish:pages=write kernel-newest-guix.yml:publish:id-token=write"
  may+=" kernel-update.yml:plan:issues=read kernel-update.yml:report:issues=write"
  may+=" kernel-update.yml:advance:contents=write "
  while IFS= read -r f; do
    file=$(basename "$f")
    while IFS= read -r job; do
      jobs=$((jobs + 1))
      for grant in contents=write issues=read issues=write pages=write \
        id-token=write actions=read actions=write pull-requests=write; do
        [[ "$may" != *" $file:$job:$grant "* ]] || continue
        J=$job K=${grant%=*} V=${grant#*=} \
          yq '.jobs[strenv(J)].permissions[strenv(K)] = strenv(V)' "$f" >"$out"
        ! wf_rule_permissions_jobs "$out" "$file" >/dev/null ||
          { echo "$file: job $job may get $grant" >&2; bad=1; }
      done
      for grant in KERNEL_UPDATE_SIGNING_KEY SUBSTITUTE_SIGNING_KEY GH_PAT; do
        # the jobs with a key of their own are covered by the rows above
        case "$file:$job:$grant" in
          kernel-build.yml:publish:SUBSTITUTE_SIGNING_KEY) continue ;;
          kernel-update.yml:publish:SUBSTITUTE_SIGNING_KEY) continue ;;
          kernel-newest-guix.yml:publish:SUBSTITUTE_SIGNING_KEY) continue ;;
          kernel-update.yml:commit:KERNEL_UPDATE_SIGNING_KEY) continue ;;
        esac
        J=$job V="\${{ secrets.$grant }}" \
          yq '.jobs[strenv(J)].steps += [{"run": "true", "env": {"K": strenv(V)}}]' "$f" >"$out"
        ! wf_rule_secrets "$out" "$file" >/dev/null ||
          { echo "$file: job $job may use $grant" >&2; bad=1; }
      done
    done < <(wf_jq "$f" '.jobs | keys[]')
  done < <(wf_real "$WF_DIR")
  ((jobs >= 16))
  [[ "$bad" -eq 0 ]]
}

# ---------------------------------------------------------- kernel-build.yml

# step_of JOB JQ_FILTER: index of the only step of JOB in kernel-build.yml that
# matches; fails when there is none or more than one.
step_of() {
  local found
  found=$(wf_jq "$KBUILD" --arg j "$1" \
    ".jobs[\$j].steps | to_entries[] | select(.value | $2) | .key") || return 1
  [[ "$found" =~ ^[0-9]+$ ]] || {
    echo "job $1: want exactly one step matching '$2', got '$found'" >&2
    return 1
  }
  echo "$found"
}

runs() { echo "((.run // \"\") | test(\"$1\"))"; }
uses() { echo "((.uses // \"\") | startswith(\"$1@\"))"; }

KEY_STEP='[.env // {} | .[] | tostring | select(test("secrets\\.SUBSTITUTE_SIGNING_KEY"))] | length > 0'

@test "CI-T168 kernel-build.yml triggers exactly on pull_request and push to master, and by hand" {
  wf_need "$KBUILD"
  [[ "$(wf_triggers "$KBUILD" | sort | tr '\n' ' ')" == "pull_request push workflow_dispatch " ]]
  [[ "$(wf_jq "$KBUILD" -c '.on.pull_request.branches')" == '["master"]' ]]
  [[ "$(wf_jq "$KBUILD" -c '.on.push.branches')" == '["master"]' ]]
  [[ "$(wf_jq "$KBUILD" '.on.pull_request.types // ["synchronize"] | index("synchronize") != null')" == true ]]
}

@test "CI-T169 the path filter matcher follows GitHub's pattern rules" {
  local f="$TEST_ROOT/w.yml"
  cat >"$f" <<'YML'
on:
  push:
    paths: ['channel/**', 'scripts/*.sh', '**/x.lock', 'docs/**', '!docs/**.md']
  pull_request:
    paths-ignore: ['**.md', 'tests/**']
YML
  wf_path_runs "$f" push channel/a/b.scm
  wf_path_runs "$f" push scripts/verify.sh
  run ! wf_path_runs "$f" push scripts/lib/a.sh
  wf_path_runs "$f" push x.lock
  wf_path_runs "$f" push ci/x.lock
  wf_path_runs "$f" push docs/a.txt
  run ! wf_path_runs "$f" push docs/a.md
  run ! wf_path_runs "$f" push README.md
  wf_path_runs "$f" pull_request ci/x.lock
  run ! wf_path_runs "$f" pull_request docs/a.md
  run ! wf_path_runs "$f" pull_request tests/unit/a.bats
}

@test "CI-T169 a change to anything the kernel build depends on starts kernel-build.yml" {
  wf_need "$KBUILD"
  local aux=channel/thinkpad-p14s-gen1-amd/packages/aux-files p event bad=0
  for event in pull_request push; do
    for p in \
      channel/thinkpad-p14s-gen1-amd/packages/linux.scm \
      "$aux/p14s-gen1-amd.defconfig" \
      keys/kernel-org.gpg \
      keys/signatures/linux-7.3.12.tar.sign \
      ci/channels.lock \
      ci/image.lock \
      ci/setup-guix.sh \
      scripts/verify.sh \
      scripts/stages/build \
      scripts/stages/post-build \
      scripts/lib/build-cores.sh \
      scripts/lib/kernel-release.sh \
      scripts/export-kernel.sh \
      scripts/wait-for-artifact.sh \
      scripts/lib/export-nar.scm \
      .github/workflows/kernel-build.yml; do
      wf_path_runs "$KBUILD" "$event" "$p" || { echo "$event: $p does not start it" >&2; bad=1; }
    done
  done
  [[ "$bad" -eq 0 ]]
}

@test "CI-T169 documentation and unit test changes do not start kernel-build.yml" {
  wf_need "$KBUILD"
  local p event bad=0
  for event in pull_request push; do
    for p in README.md docs/ci.md keys/README.md \
      openspec/changes/build-kernel-in-ci/design.md tests/unit/lint.bats; do
      ! wf_path_runs "$KBUILD" "$event" "$p" || { echo "$event: $p starts it" >&2; bad=1; }
    done
  done
  [[ "$bad" -eq 0 ]]
}

@test "CI-T169 kernel-build.yml filters pull requests and pushes by the same paths" {
  wf_need "$KBUILD"
  local q='{paths: .on[$e].paths, ignore: .on[$e]["paths-ignore"]}'
  [[ "$(wf_jq "$KBUILD" -c --arg e pull_request "$q")" == "$(wf_jq "$KBUILD" -c --arg e push "$q")" ]]
}

@test "CI-T170 the build job has no secret, no environment, a read-only token and 90 minutes" {
  wf_need "$KBUILD"
  local refs
  [[ "$(wf_jq "$KBUILD" '.jobs.build | type')" == object ]]
  refs=$(wf_secret_refs "$KBUILD")
  [[ "$(jq '[.[] | select(.path[0] != "jobs" or .path[1] == "build")] | length' <<<"$refs")" == 0 ]]
  [[ "$(wf_jq "$KBUILD" '.jobs.build | has("environment") or has("secrets")')" == false ]]
  [[ "$(wf_jq "$KBUILD" '.jobs.build.permissions // .permissions
    | type == "object" and all(to_entries[];
        .value == "none" or (.key == "contents" and .value == "read"))')" == true ]]
  [[ "$(wf_jq "$KBUILD" '.jobs.build["timeout-minutes"]')" == 90 ]]
}

@test "CI-T171 the build job runs verify.sh from build to post-build with results under runner temp" {
  wf_need "$KBUILD"
  [[ "$(wf_jq "$KBUILD" "$JQ_TEMP_DEFS"'
    [.jobs.build as $job | $job.steps[]?
     | select((.run // "") | test("scripts/verify\\.sh\\s+--from\\s+build\\s+--to\\s+post-build(\\s|$)"))
     | select(results_under_temp($job))] | length')" == 1 ]]
}

@test "CI-T171 a failed build fails the build job: no continue-on-error and no pipe" {
  wf_need "$KBUILD"
  local i
  i=$(step_of build "$(runs 'scripts/verify\\.sh')")
  [[ "$(wf_jq "$KBUILD" --argjson i "$i" '.jobs.build as $job | $job.steps[$i]
    | ($job | has("continue-on-error")) or has("continue-on-error")
      or (.run | contains("|"))')" == false ]]
}

@test "CI-T172 the build job verifies, then exports, then uploads the kernel" {
  wf_need "$KBUILD"
  local verify export_step upload
  verify=$(step_of build "$(runs 'scripts/verify\\.sh')")
  export_step=$(step_of build "$(runs 'scripts/export-kernel\\.sh')")
  upload=$(step_of build "$(uses actions/upload-artifact) and .with.name == \"kernel\"")
  ((verify < export_step && export_step < upload))
  [[ "$(wf_jq "$KBUILD" --argjson i "$export_step" '.jobs.build.steps[$i] | has("continue-on-error")')" == false ]]
}

@test "CI-T172 the kernel artifact holds the exported directory, for 14 days, only after success" {
  wf_need "$KBUILD"
  local export_step upload path
  export_step=$(step_of build "$(runs 'scripts/export-kernel\\.sh')")
  upload=$(step_of build "$(uses actions/upload-artifact) and .with.name == \"kernel\"")
  [[ "$(wf_jq "$KBUILD" --argjson i "$upload" '.jobs.build.steps[$i] | has("if")')" == false ]]
  [[ "$(wf_jq "$KBUILD" --argjson i "$upload" '.jobs.build.steps[$i].with["retention-days"]')" == 14 ]]
  [[ "$(wf_jq "$KBUILD" --argjson i "$upload" '.jobs.build.steps[$i].with["if-no-files-found"]')" == error ]]
  wf_sandbox
  wf_exec_step "$KBUILD" build "$export_step"
  # exactly one argument, OUTDIR: CI exports the real kernel, not a STORE-ITEM
  [[ "$(wc -l <"$WF_REC/export.args")" -eq 1 ]]
  path=$(wf_jq "$KBUILD" --argjson i "$upload" '.jobs.build.steps[$i].with.path')
  [[ "$(wf_step_path "$KBUILD" build "$upload" "$path")" == \
    "$(cd "$WF_WS" && realpath -m -- "$(cat "$WF_REC/export.args")")" ]]
}

@test "CI-T173 the build job checks out the pull request head and installs Guix before using it" {
  wf_need "$KBUILD"
  local checkout setup need
  checkout=$(step_of build "$(uses actions/checkout)")
  [[ "$(wf_jq "$KBUILD" --argjson i "$checkout" '.jobs.build.steps[$i].with.ref // ""
    | test("github\\.event\\.pull_request\\.head\\.sha\\s*\\|\\|\\s*github\\.sha")')" == true ]]
  setup=$(step_of build "$(runs 'ci/setup-guix\\.sh')")
  need=$(wf_jq "$KBUILD" '[.jobs.build.steps | to_entries[]
    | select((.value.run // "") | test("(^|[\\s;&|(])guix\\s|verify\\.sh|export-kernel\\.sh")) | .key] | min')
  ((checkout < setup && setup < need))
}

# master_keeps_run GROUP: is the concurrency group of a run outside pull
# requests its own, so that no other run can cancel it (running or pending)?
master_keeps_run() {
  local re='\$\{\{[[:space:]]*((github\.event\.pull_request\.number|github\.head_ref)[[:space:]]*\|\|[[:space:]]*)?github\.run_id[[:space:]]*\}\}'
  [[ "$1" =~ $re ]]
}

@test "CI-T174 no workflow-level concurrency can cancel a run on master" {
  master_keeps_run 'k-${{ github.event.pull_request.number || github.run_id }}'
  run ! master_keeps_run 'k-${{ github.event.pull_request.number || github.ref }}'
  run ! master_keeps_run 'kernel-build'
  wf_need "$KBUILD"
  [[ "$(wf_jq "$KBUILD" 'has("concurrency")')" == true ]] || return 0
  master_keeps_run "$(wf_jq "$KBUILD" '.concurrency | if type == "object" then .group else . end')"
}

@test "CI-T175 publish needs build and runs only on master" {
  wf_need "$KBUILD"
  [[ "$(wf_jq "$KBUILD" '.jobs.publish.needs | if type == "array" then . else [.] end | index("build") != null')" == true ]]
  [[ "$(wf_jq "$KBUILD" '.jobs.publish.if')" == "github.ref == 'refs/heads/master'" ]]
}

@test "CI-T176 publish jobs run one at a time and are not cancelled while running" {
  wf_need "$KBUILD"
  [[ "$(wf_jq "$KBUILD" '.jobs.publish.concurrency
    | type == "object" and (.group | type) == "string" and (.group | length) > 0
      and (.group | contains("${{") | not) and .["cancel-in-progress"] == false')" == true ]]
}

@test "CI-T177 publish authenticates the pushed commit before any step has the key" {
  wf_need "$KBUILD"
  local checkout fetch setup auth key
  checkout=$(step_of publish "$(uses actions/checkout)")
  fetch=$(step_of publish "$(runs 'git fetch origin keyring:keyring')")
  setup=$(step_of publish "$(runs 'ci/setup-guix\\.sh')")
  auth=$(step_of publish "$(runs 'scripts/authenticate-channel\\.sh')")
  key=$(step_of publish "$KEY_STEP")
  ((checkout < fetch && fetch < setup && setup < auth && auth < key))
  [[ "$(wf_jq "$KBUILD" --argjson i "$checkout" '.jobs.publish.steps[$i].with
    | (.["fetch-depth"] | tostring) == "0"
      and ((.ref // "${{ github.sha }}") | test("^\\$\\{\\{\\s*github\\.sha\\s*\\}\\}$"))')" == true ]]
  [[ "$(wf_jq "$KBUILD" --argjson i "$auth" '.jobs.publish.steps[$i] | has("if") or (.run | contains("|"))')" == false ]]
}

@test "CI-T177 publish downloads the kernel artifact before signing" {
  wf_need "$KBUILD"
  local download key
  download=$(step_of publish "$(uses actions/download-artifact) and .with.name == \"kernel\"")
  key=$(step_of publish "$KEY_STEP")
  ((download < key))
}

# Run the key step in the sandbox, with the artifact where download-artifact
# puts it. Sets KEY_STEP_INDEX, ARTIFACT_DIR, and status and output (run).
run_key_step() { # [STUB_EXIT_STATUS]
  local download path
  wf_need "$KBUILD"
  wf_sandbox
  KEY_STEP_INDEX=$(step_of publish "$KEY_STEP")
  download=$(step_of publish "$(uses actions/download-artifact) and .with.name == \"kernel\"")
  path=$(wf_jq "$KBUILD" --argjson i "$download" '.jobs.publish.steps[$i].with.path // "."')
  ARTIFACT_DIR=$(wf_step_path "$KBUILD" publish "$download" "$path")
  mkdir -p "$ARTIFACT_DIR"
  : >"$ARTIFACT_DIR/kernel.nar.zst"
  : >"$ARTIFACT_DIR/kernel.json"
  WF_STUB_RC=${1:-0} run wf_exec_step "$KBUILD" publish "$KEY_STEP_INDEX"
  echo "$output"
}

# site_arg N: argument N the site script was called with, as an absolute path.
site_arg() {
  (cd "$WF_WS" && realpath -m -- "$(sed -n "$1p" "$WF_REC/site.args")")
}

# No file in the fake checkout or runner temp still holds the key, and the step
# printed none of it.
assert_key_gone() {
  [[ ! -e "$(site_arg 2)" ]] || { echo "the key file is still there" >&2; return 1; }
  run command grep -rl MARKER-5f3a91 "$WF_WS" "$WF_RT"
  [[ "$status" -eq 1 ]] || { echo "the key is left in: $output" >&2; return 1; }
}

@test "CI-T178 the key step gives the site script the downloaded kernel and a private key file under runner temp" {
  run_key_step
  [[ "$status" -eq 0 ]]
  [[ "$output" != *MARKER-5f3a91* ]]
  [[ "$(wc -l <"$WF_REC/site.args")" -eq 4 ]]
  [[ -n "$(sed -n 4p "$WF_REC/site.args")" ]]
  [[ "$(site_arg 1)" == "$ARTIFACT_DIR" ]]
  [[ "$(site_arg 2)" == "$WF_RT"/* ]]
  [[ "$(cat "$WF_REC/key.content")" == "$WF_KEY_MARKER" ]]
  [[ "$(cat "$WF_REC/key.mode")" =~ ^[46]00$ ]]
  [[ ! -e "$WF_REC/out-not-empty" ]]
}

@test "CI-T178 the key file is outside the site and every uploaded path" {
  run_key_step
  [[ "$status" -eq 0 ]]
  local key i path dir
  key=$(site_arg 2)
  [[ "$key" != "$(site_arg 3)"/* ]]
  [[ "$key" != "$ARTIFACT_DIR"/* ]]
  while read -r i; do
    path=$(wf_jq "$KBUILD" --argjson i "$i" '.jobs.publish.steps[$i].with.path // "_site"')
    dir=$(wf_step_path "$KBUILD" publish "$i" "$path")
    [[ "$key" != "$dir" && "$key" != "${dir%/}"/* ]] || { echo "step $i uploads the key" >&2; return 1; }
  done < <(wf_jq "$KBUILD" '.jobs.publish.steps | to_entries[]
    | select((.value.uses // "") | test("^actions/upload-(artifact|pages-artifact)@")) | .key')
}

@test "CI-T178 the key step deletes the key file and leaves no copy of the key" {
  run_key_step
  [[ "$status" -eq 0 ]]
  [[ -s "$WF_REC/key.content" ]]
  assert_key_gone
}

@test "CI-T178 when the site script fails the key step fails and still deletes the key" {
  run_key_step 1
  [[ "$status" -ne 0 ]]
  [[ "$output" != *MARKER-5f3a91* ]]
  [[ -s "$WF_REC/key.content" ]]
  assert_key_gone
}

@test "CI-T179 publish uploads the signed site and deploys it, after the site step" {
  run_key_step
  [[ "$status" -eq 0 ]]
  local upload deploy path
  upload=$(step_of publish "$(uses actions/upload-pages-artifact)")
  deploy=$(step_of publish "$(uses actions/deploy-pages)")
  ((KEY_STEP_INDEX < upload && upload < deploy))
  path=$(wf_jq "$KBUILD" --argjson i "$upload" '.jobs.publish.steps[$i].with.path // "_site"')
  [[ "$(wf_step_path "$KBUILD" publish "$upload" "$path")" == "$(site_arg 3)" ]]
}

@test "CI-T179 no publish step runs after an earlier one failed" {
  wf_need "$KBUILD"
  [[ "$(wf_jq "$KBUILD" '.jobs.publish
    | (has("continue-on-error") | not)
      and (.steps | length > 0 and all(.[];
        (has("continue-on-error") | not)
        and (.if // "" | tostring | test("always\\(\\)|failure\\(\\)|!\\s*cancelled\\(\\)") | not)))')" == true ]]
}

@test "CI-T180 publish uses only GitHub's own actions and builds or exports nothing" {
  wf_need "$KBUILD"
  [[ "$(wf_jq "$KBUILD" '.jobs.publish | (has("uses") | not)
    and ([.steps[].uses // empty] | length > 0 and all(.[]; startswith("actions/")))')" == true ]]
  run ! command grep -qE 'verify\.sh|guix[[:space:]]+build|export-kernel\.sh' \
    <<<"$(wf_jq "$KBUILD" '.jobs.publish.steps[].run // empty')"
}

# ------------------------------- the site is deployed only once it is listed

# deploy_jobs: "file job" for every job of a real workflow that deploys Pages.
deploy_jobs() {
  local f
  while IFS= read -r f; do
    wf_jq "$f" --arg file "$(basename "$f")" '.jobs | to_entries[]
      | select([.value.steps[]?.uses // ""
                | startswith("actions/deploy-pages@")] | any)
      | "\($file) \(.key)"'
  done < <(wf_real "$WF_DIR")
}

WAIT_RUN='^\s*scripts/wait-for-artifact\.sh\s+github-pages\s*$'

@test "CI-T400b every deploy-pages step has, right before it, the wait for the uploaded site" {
  wf_need "$KBUILD"
  wf_need "$UPDATE"
  local rows file job out bad=0
  rows=$(deploy_jobs)
  [[ "$(sort <<<"$rows")" == \
    $'kernel-build.yml publish\nkernel-newest-guix.yml publish\nkernel-update.yml publish' ]]
  while read -r file job; do
    out=$(wf_jq "$WF_DIR/$file" --arg j "$job" --arg wait "$WAIT_RUN" '
      .jobs[$j] as $job | $job.steps as $s
      | [$s | to_entries[] | select(.value.uses // "" | startswith("actions/deploy-pages@")) | .key] as $deploys
      | [$s | to_entries[] | select(.value.uses // "" | startswith("actions/upload-pages-artifact@")) | .key] as $uploads
      | $deploys[] as $d | $s[$d - 1] as $w
      | (select($d == 0 or ($w.run // "" | test($wait) | not))
         | "the step before the deployment does not wait for github-pages"),
        (select($uploads | any(. < $d - 1) | not) | "the wait is not after the upload"),
        (select($w | has("if") or has("continue-on-error"))
         | "the wait has if: or continue-on-error"),
        (select([$job.env, $w.env | . // {} | .[] | tostring
                 | select(test("secrets\\.(?!GITHUB_TOKEN)"))] | length > 0)
         | "a key reaches the wait"),
        (select([$w.env // {} | .[] | tostring
                 | select(test("^\\$\\{\\{\\s*(github\\.token|secrets\\.GITHUB_TOKEN)\\s*\\}\\}$"))]
                | length == 0)
         | "the wait does not get the token of the job"),
        (select($job.permissions
                != {"contents": "read", "pages": "write", "id-token": "write"})
         | "the permissions of the job changed")')
    [[ -z "$out" ]] || { echo "$file $job: $out" >&2; bad=1; }
  done <<<"$rows"
  [[ "$bad" -eq 0 ]]
}

# The real script, in the step as written, against a fake API that lists the
# site only at the second request.
@test "CI-T400b the wait step of each deployment waits until this run's site is listed" {
  wf_need "$KBUILD"
  wf_need "$UPDATE"
  local rows file job i
  export SIM_FIXTURES="$WF_FIXTURES/sim" SIM="$TEST_ROOT/sim" SIM_JOB=publish
  export SIM_JOBDIR="$TEST_ROOT/job" SIM_JOB_LIMIT=1800
  export API_SOURCE="$WF_FIXTURES/api/answers" API_ANSWERS="$TEST_ROOT/answers"
  export API_LOG="$TEST_ROOT/api.log" API_TOKEN=expr
  export GITHUB_RUN_ID=4242 GITHUB_API_URL=https://api.github.com
  export BASH_ENV="$SIM_FIXTURES/bash-env"
  export PATH="$WF_FIXTURES/api:$SIM_FIXTURES/bin:$PATH"
  unset GH_TOKEN GITHUB_TOKEN
  rows=$(deploy_jobs)
  [[ -n "$rows" ]]
  while read -r file job; do
    rm -rf "${SIM:?}" "${SIM_JOBDIR:?}" "${API_ANSWERS:?}" \
      "${TEST_ROOT:?}/workspace" "${TEST_ROOT:?}/runner-temp" "${TEST_ROOT:?}/record"
    mkdir -p "$SIM" "$SIM_JOBDIR" "$API_ANSWERS"
    echo 0 >"$SIM_JOBDIR/clock"
    : >"$API_LOG"
    : >"$API_ANSWERS/1.list"
    echo 'github-pages false' >"$API_ANSWERS/2.list"
    wf_sandbox
    cp "$REPO_ROOT/scripts/wait-for-artifact.sh" "$WF_WS/scripts/"
    i=$(wf_jq "$WF_DIR/$file" --arg j "$job" --arg wait "$WAIT_RUN" '
      [.jobs[$j].steps | to_entries[] | select(.value.run // "" | test($wait)) | .key][0] // ""')
    [[ -n "$i" ]] || { echo "$file: no wait step" >&2; return 1; }
    wf_exec_step "$WF_DIR/$file" "$job" "$i"
    [[ "$(wc -l <"$API_LOG")" -eq 2 ]]
    [[ "$(cut -f2 "$API_LOG" | sort -u)" == yes ]]
  done <<<"$rows"
}
