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
  for i in "$PUBLISHED" "$VERIFY" "$EXPORT"; do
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

# report_runs STATUS STORE_PATH: does the report step run when the earlier steps
# ended as STATUS (success or failure) and the published step gave STORE_PATH?
# Evaluates its if: as GitHub does: success() is implied without a status check.
report_runs() {
  local cond known=0 ok=0 failed=0 output='steps.published.outputs.store_path'
  [[ -z "$2" ]] || known=1
  if [[ "$1" == success ]]; then ok=1; else failed=1; fi
  cond=$(rk_condition "$KBUILD" "$REPORT") || return 2
  cond=${cond#'${{'}
  cond=${cond%'}}'}
  [[ "$cond" =~ (success|failure|always|cancelled)\(\) ]] ||
    cond="success() && (${cond:-always()})"
  cond=${cond//"$output != ''"/$known}
  cond=${cond//"$output == ''"/$((1 - known))}
  cond=${cond//"$output"/$known}
  cond=${cond//'success()'/$ok}
  cond=${cond//'failure()'/$failed}
  cond=${cond//'always()'/1}
  cond=${cond//'cancelled()'/0}
  [[ "$cond" =~ ^[01\ \!\&\|\(\)]+$ ]] || {
    echo "cannot evaluate the condition of the report step: $cond" >&2
    return 2
  }
  ((cond))
}

@test "CI-T278 the report runs after a failed step too, but not without the kernel's store path" {
  steps_of_table
  local row status path want got
  for row in success:/gnu/store/k:0 failure:/gnu/store/k:0 failure::1; do
    IFS=: read -r status path want <<<"$row"
    got=0
    report_runs "$status" "$path" || got=$?
    echo "earlier steps: $status, store path: '$path', step skipped: $got, want $want"
    [[ "$got" -eq "$want" ]]
  done
}

# report_line STATUS SOURCE: run the report step with the real script, after a
# build that ended as STATUS, and print the line it adds to the summary.
report_line() {
  local values id
  id=$(wf_jq "$KBUILD" --argjson i "$VERIFY" '.jobs.build.steps[$i].id // ""')
  values=$(jq -n --arg status "$1" --arg source "$2" --arg id "$id" '{
    "steps.stored.outputs.source || steps.published.outputs.source": $source,
    "steps.published.outputs.store_path": "/gnu/store/the-kernel",
    "job.status": $status}
    + if $id == "" then {} else
      {("steps.\($id).outcome"): $status, ("steps.\($id).conclusion"): $status}
      end')
  rm -f "$TEST_ROOT/summary"
  GITHUB_STEP_SUMMARY="$TEST_ROOT/summary" rk_exec_step "$KBUILD" "$REPORT" "$values" >&2 ||
    return 1
  [[ "$(wc -l <"$TEST_ROOT/summary")" -eq 1 ]] || return 1
  cat "$TEST_ROOT/summary"
}

@test "CI-T279 a run whose build failed does not report its kernel as compiled" {
  steps_of_table
  wf_sandbox
  cp "$REPO_ROOT/scripts/reuse-kernel.sh" "$WF_WS/scripts/"
  local line passed status

  passed=$(report_line success compiled)
  echo "passed: $passed"
  [[ "$passed" == *"/gnu/store/the-kernel"*": compiled" ]]

  # A kernel that was obtained stays obtained, whatever failed afterwards.
  line=$(report_line failure downloaded)
  echo "failed, downloaded: $line"
  [[ "$line" == *"/gnu/store/the-kernel"*"downloaded from the site"* ]]
  line=$(report_line failure reused)
  echo "failed, reused: $line"
  [[ "$line" == *"/gnu/store/the-kernel"*"reused from an earlier run"* ]]

  # Nothing was obtained and the build failed: the line says that it failed.
  line=$(report_line failure compiled)
  echo "failed, nothing obtained: $line"
  [[ "$line" == *"/gnu/store/the-kernel"* && "${line,,}" == *fail* ]]
  [[ "$line" != *": compiled" && "$line" != *"downloaded from"* && "$line" != *"reused from"* ]]

  # A source left empty by a failed step is no reason for the report to fail.
  for status in success failure; do
    report_line "$status" ""
  done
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
  # kernel-update.yml and kernel-newest-guix.yml publish too, so they name the
  # site; they are checked below.
  local others="$TEST_ROOT/others" f row file jobs
  mkdir -p "$others"
  while IFS= read -r f; do
    case ${f##*/} in
      kernel-update.yml | kernel-newest-guix.yml) ;;
      *) cp "$f" "$others/" ;;
    esac
  done < <(wf_real "$WF_DIR")
  run rk_trust_violations "$others" "$REPO_ROOT/ci/setup-guix.sh"
  echo "$output"
  [[ "$status" -eq 0 && -z "$output" ]]
  # FILE:JOBS, the jobs of that file that may name the site.
  for row in 'kernel-update.yml:confirm publish advance' \
    'kernel-newest-guix.yml:check confirm publish'; do
    file=$WF_DIR/${row%%:*} jobs=${row#*:}
    [[ -f "$file" ]] || continue
    run command grep -E 'reuse-kernel\.sh|substitutes\.pub|archive[[:space:]]+--authorize' \
      "$file"
    echo "$output"
    [[ "$status" -eq 1 ]]
    [[ "$(wf_jq "$file" --arg site "$RK_SITE" --arg may "$jobs" '
      [ (del(.jobs) | .. | strings | select(contains($site))),
        (.jobs | to_entries[]
         | select(.key as $k | $may | split(" ") | index($k) == null)
         | select([.value | .. | strings | contains($site)] | any) | .key) ]
      | length')" == 0 ]]
  done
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
