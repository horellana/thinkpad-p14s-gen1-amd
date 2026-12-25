#!/usr/bin/env bats
# How kernel-build.yml reuses built kernels: the steps of job build, the cache
# that only pull requests use, and the only job that trusts the site's key.
# Checks: tests/fixtures/reuse-kernel/workflows.bash, proved against samples
# made from workflows/good.yml there. WF_DIR overrides .github/workflows.

# The jq programs are single-quoted on purpose; bats runs each test in a subshell.
# shellcheck disable=SC2016,SC2030,SC2031

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  load ../fixtures/workflows/lib
  load ../fixtures/reuse-kernel/workflows
  common_setup
  KBUILD="$WF_DIR/kernel-build.yml"
  GOOD="$RK_WF_FIXTURES/good.yml"
}

teardown() {
  common_teardown
}

# steps_of_table: set the index of every step of the table.
steps_of_table() {
  wf_need "$KBUILD" || return 1
  CHECKOUT=$(rk_step "$KBUILD" "$RK_CHECKOUT") &&
    SETUP=$(rk_step "$KBUILD" "$RK_SETUP") &&
    PUBLISHED=$(rk_step "$KBUILD" "$RK_PUBLISHED") &&
    CACHE=$(rk_step "$KBUILD" "$RK_CACHE") &&
    STORED=$(rk_step "$KBUILD" "$RK_STORED") &&
    VERIFY=$(rk_step "$KBUILD" "$RK_VERIFY") &&
    EXPORT=$(rk_step "$KBUILD" "$RK_EXPORT") &&
    REPORT=$(rk_step "$KBUILD" "$RK_REPORT") &&
    COPY=$(rk_step "$KBUILD" "$RK_COPY") &&
    SAVE=$(rk_step "$KBUILD" "$RK_SAVE")
}

@test "CI-T219 the build job looks for a kernel after installing Guix and before building, then reports and stores" {
  steps_of_table
  local order=("$CHECKOUT" "$SETUP" "$PUBLISHED" "$CACHE" "$STORED" "$VERIFY"
    "$EXPORT" "$REPORT" "$COPY" "$SAVE") i
  echo "step indexes: ${order[*]}"
  for ((i = 1; i < ${#order[@]}; i++)); do
    ((order[i - 1] < order[i]))
  done
  local upload
  while read -r upload; do
    ((SAVE < upload))
  done < <(wf_jq "$KBUILD" '.jobs.build.steps | to_entries[]
    | select((.value.uses // "") | startswith("actions/upload-artifact@")) | .key')
  [[ "$(rk_field "$KBUILD" "$CACHE" '.uses | startswith("actions/cache/restore@")')" == true ]]
}

@test "CI-T219 each step of the build job runs under the planned condition" {
  steps_of_table
  local i stored_it
  for i in "$PUBLISHED" "$VERIFY" "$EXPORT" "$REPORT"; do
    [[ -z "$(rk_condition "$KBUILD" "$i")" ]]
  done
  [[ "$(rk_condition "$KBUILD" "$CACHE")" == \
    "github.event_name == 'pull_request' && steps.published.outputs.source != 'downloaded'" ]]
  [[ "$(rk_condition "$KBUILD" "$STORED")" == \
    "github.event_name == 'pull_request' && steps.cache.outputs.cache-hit == 'true'" ]]
  stored_it="github.event_name == 'pull_request' && steps.published.outputs.source != 'downloaded'"
  stored_it+=" && steps.cache.outputs.cache-hit != 'true'"
  [[ "$(rk_condition "$KBUILD" "$COPY")" == "$stored_it" ]]
  [[ "$(rk_condition "$KBUILD" "$SAVE")" == "$stored_it" ]]
}

@test "CI-T219 the published and stored steps ask the script and pass its answer on as outputs" {
  steps_of_table
  wf_sandbox
  rk_stub_script
  local args
  rk_exec_step "$KBUILD" "$PUBLISHED" '{}'
  mapfile -t args <"$WF_REC/reuse.args"
  [[ "${#args[@]}" -eq 2 && "${args[0]}" == published ]]
  [[ "${args[1]}" == "https://$RK_SITE" ]]
  [[ "$(cat "$WF_REC/github_output")" == source=from-the-stub ]]

  rm "$WF_REC/github_output"
  rk_exec_step "$KBUILD" "$STORED" '{}'
  mapfile -t args <"$WF_REC/reuse.args"
  [[ "${#args[@]}" -eq 2 && "${args[0]}" == stored ]]
  [[ "${args[1]}" == "$WF_RT/stored-kernel" ]]
  [[ "$(cat "$WF_REC/github_output")" == source=from-the-stub ]]
}

@test "CI-T219 the report step names the store path and the stored source, or else the published one" {
  steps_of_table
  local source='steps.stored.outputs.source || steps.published.outputs.source'
  # The source reaches the script through env:, not pasted into the command.
  [[ "$(rk_field "$KBUILD" "$REPORT" '.env // {} | [.[]]
    | any(. == "${{ '"$source"' }}")')" == true ]]
  [[ "$(rk_field "$KBUILD" "$REPORT" '.run | test("outputs\\.source")')" == false ]]

  wf_sandbox
  rk_stub_script
  rk_exec_step "$KBUILD" "$REPORT" "$(jq -n --arg source "$source" '{
    ($source): "reused",
    "steps.published.outputs.store_path": "/gnu/store/the-kernel"}')"
  [[ "$(cat "$WF_REC/reuse.args")" == $'report\n/gnu/store/the-kernel\nreused' ]]
}

@test "CI-T220 only the build job of kernel-build.yml uses the cache, to restore and save, on pull requests" {
  local f bad=0
  wf_need "$KBUILD"
  while IFS= read -r f; do
    rk_cache_violations "$f" || bad=1
  done < <(wf_real "$WF_DIR")
  ((bad == 0))
  [[ "$(wf_jq "$KBUILD" -r '[.jobs.build.steps[].uses // empty
    | select(startswith("actions/cache")) | sub("@.*"; "")] | join(" ")')" == \
    "actions/cache/restore actions/cache/save" ]]
}

# cache_sample YQ_EXPRESSION [NAME]: good.yml changed by the expression must be
# rejected when read as NAME.
cache_sample() {
  local out="$TEST_ROOT/sample.yml"
  yq "$1" "$GOOD" >"$out" || return 1
  run rk_cache_violations "$out" "${2:-kernel-build.yml}"
  echo "$1 as ${2:-kernel-build.yml}: $output"
  [[ "$status" -eq 1 && -n "$output" ]]
}

@test "CI-T220 the cache check accepts the good sample and rejects each unsafe one" {
  run rk_cache_violations "$GOOD" kernel-build.yml
  echo "$output"
  [[ "$status" -eq 0 && -z "$output" ]]

  cache_sample 'del(.jobs.build.steps[0].if)'
  cache_sample 'del(.jobs.build.steps[1].if)'
  cache_sample '.jobs.build.steps[1].if += " || always()"'
  cache_sample '.jobs.build.steps[0].if = "always()"'
  cache_sample ".jobs.build.steps[0].if = \"github.event_name != 'push' && true\""
  cache_sample '.jobs.build.steps[0].uses |= sub("/restore"; "")'
  cache_sample '.jobs.publish.steps += [.jobs.build.steps[0]]'
  cache_sample '.' ci.yml
}

@test "CI-T221 the cache is saved where and under the key it is restored from, matched exactly" {
  steps_of_table
  local key='kernel-v1-${{ steps.published.outputs.store_hash }}' i
  for i in "$CACHE" "$SAVE"; do
    [[ "$(rk_field "$KBUILD" "$i" '.with.path')" == '${{ runner.temp }}/stored-kernel' ]]
    [[ "$(rk_field "$KBUILD" "$i" '.with.key')" == "$key" ]]
    [[ "$(rk_field "$KBUILD" "$i" '.with | has("restore-keys")')" == false ]]
  done
}

@test "CI-T222 a kernel is copied and saved only after it passed the checks and was exported" {
  steps_of_table
  local i condition
  for i in "$COPY" "$SAVE"; do
    ((VERIFY < i && EXPORT < i))
    condition=$(rk_condition "$KBUILD" "$i")
    [[ ! "$condition" =~ (always|failure|cancelled)[[:space:]]*\( ]]
  done
}

@test "CI-T223 only the build job asks for kernels, and nothing else trusts the site" {
  wf_need "$KBUILD"
  run rk_trust_violations "$WF_DIR" "$REPO_ROOT/ci/setup-guix.sh"
  echo "$output"
  [[ "$status" -eq 0 && -z "$output" ]]
  [[ "$(wf_jq "$KBUILD" '[.jobs.build.steps[].run // empty
    | select(test("reuse-kernel\\.sh"))] | length')" -ge 1 ]]
}

# trust_sample CHANGE: a copy of the good sample as the only workflows, changed
# by the shell command CHANGE, must be rejected.
trust_sample() {
  local dir="$TEST_ROOT/sample"
  rm -rf "$dir"
  mkdir -p "$dir/wf"
  cp "$GOOD" "$dir/wf/kernel-build.yml"
  printf 'name: ci\njobs:\n  unit:\n    steps:\n      - run: echo\n' >"$dir/wf/ci.yml"
  echo 'guix pull' >"$dir/setup.sh"
  (cd "$dir" && eval "$1") || return 1
  run rk_trust_violations "$dir/wf" "$dir/setup.sh"
  echo "$1: $output"
  [[ "$status" -eq "${2:-1}" ]]
}

@test "CI-T223 the trust check accepts the good sample and rejects each leak of the key or the call" {
  trust_sample true 0
  trust_sample "yq -i '.jobs.publish.steps[0].run = \"scripts/reuse-kernel.sh published x\"' wf/kernel-build.yml"
  trust_sample "yq -i '.jobs.unit.steps[0].run = \"scripts/reuse-kernel.sh stored x\"' wf/ci.yml"
  trust_sample "yq -i '.jobs.unit.steps[0].run = \"sudo guix archive --authorize <keys/substitutes.pub\"' wf/ci.yml"
  trust_sample "yq -i '.jobs.unit.steps[0].run = \"guix build --substitute-urls=https://$RK_SITE x\"' wf/ci.yml"
  trust_sample "echo 'guix archive --authorize <keys/substitutes.pub' >>setup.sh"
}

@test "CI-T224 the copy step puts the exported kernel at the path that is saved" {
  steps_of_table
  wf_sandbox
  mkdir -p "$WF_RT/kernel"
  echo archive >"$WF_RT/kernel/kernel.nar.zst"
  echo description >"$WF_RT/kernel/kernel.json"
  wf_exec_step "$KBUILD" build "$COPY"
  local saved
  saved=$(wf_step_path "$KBUILD" build "$SAVE" \
    "$(wf_jq "$KBUILD" --argjson i "$SAVE" '.jobs.build.steps[$i].with.path')")
  diff -r "$WF_RT/kernel" "$saved"
  # The exported one is still there to be uploaded.
  [[ -f "$WF_RT/kernel/kernel.nar.zst" && -f "$WF_RT/kernel/kernel.json" ]]
}

@test "CI-T225 a change to reuse-kernel.sh starts the workflow for pull requests and pushes" {
  wf_need "$KBUILD"
  wf_path_runs "$KBUILD" pull_request scripts/reuse-kernel.sh
  wf_path_runs "$KBUILD" push scripts/reuse-kernel.sh
}

@test "CI-T226 a bad cache never fails a run, and the checks and the export still do" {
  steps_of_table
  local i
  for i in "$CACHE" "$STORED" "$COPY" "$SAVE"; do
    [[ "$(rk_field "$KBUILD" "$i" '."continue-on-error"')" == true ]]
  done
  for i in "$VERIFY" "$EXPORT"; do
    [[ "$(rk_field "$KBUILD" "$i" '."continue-on-error" // false')" == false ]]
  done
}
