#!/usr/bin/env bats
# kernel-newest-guix.yml, the daily publication of the kernel for the newest
# Guix (CI-T430 to CI-T437): its shape, the exception of the workflow rules, and
# whole runs of it on this machine (tests/fixtures/workflows/newest-guix).
# WF_DIR overrides .github/workflows.
#
# Interface under test: the jobs check, build, confirm and publish; the site is
# asked for <hash>.narinfo with curl; Guix's newest commit comes from
# scripts/newest-guix.sh (git ls-remote); another revision runs through
# "guix time-machine"; publish names the resolved commit to
# make-substitute-site.sh in SUBSTITUTE_GUIX_COMMIT.

# The jq programs are single-quoted on purpose; bats runs each test in a
# subshell. The SIM_* settings are read by the simulator.
# shellcheck disable=SC2016,SC2030,SC2031,SC2034

bats_require_minimum_version 1.5.0

setup_file() {
  load ../helpers/common
  load ../fixtures/workflows/lib
  load ../fixtures/workflows/sim/run
  sim_setup_file
}

setup() {
  load ../helpers/common
  load ../fixtures/workflows/lib
  load ../fixtures/workflows/sim/run
  load ../fixtures/workflows/newest-guix/run
  common_setup
  GUIXWF="$WF_DIR/kernel-newest-guix.yml"
  KBUILD="$WF_DIR/kernel-build.yml"
  PUB="$WF_FIXTURES/publish"
}

teardown() {
  common_teardown
}

assert_results() { # JOB:RESULT...
  local row bad=0
  for row in "$@"; do
    [[ "$(sim_result "${row%:*}")" == "${row#*:}" ]] || {
      echo "job ${row%:*}: $(sim_result "${row%:*}"), want ${row#*:}" >&2
      bad=1
    }
  done
  ((bad == 0)) || { sim_dump >&2; return 1; }
}

# no_calls EVENT...
no_calls() {
  local event
  for event in "$@"; do
    [[ -z "$(ng_calls "$event")" ]] || {
      echo "unexpected $event" >&2
      sim_dump >&2
      return 1
    }
  done
}

# start: a simulated repository, once the workflow is there.
start() {
  wf_need "$GUIXWF" || return 1
  ng_new
}

# ------------------------------------------------------------------ CI-T430

# variant CHANGE: publish/good.yml changed by the yq expression.
variant() {
  local out="$TEST_ROOT/variant.yml"
  yq "$1" "$PUB/good.yml" >"$out" || return 1
  if cmp -s <(yq '.' "$PUB/good.yml") "$out"; then
    echo "the change changes nothing: $1" >&2
    return 1
  fi
  echo "$out"
}

@test "CI-T430 the rules allow the publish job of kernel-newest-guix.yml the substitute key and the Pages permissions, and nothing more" {
  run wf_check_all "$PUB/good.yml" kernel-newest-guix.yml
  echo "$output"
  [[ "$status" -eq 0 && -z "$output" ]]
  [[ "$(wf_failing_rules "$PUB/good.yml" kernel-newest-guix2.yml)" == \
    "permissions_jobs secrets environment" ]]
  [[ "$(wf_failing_rules "$PUB/job-renamed.yml" kernel-newest-guix.yml)" == \
    "permissions_jobs secrets environment" ]]
  local row rule change f bad=0
  for row in \
    'permissions_jobs|.jobs.publish.permissions.contents = "write"' \
    'permissions_jobs|.jobs.publish.permissions.issues = "write"' \
    'permissions_jobs|.jobs.publish.permissions.actions = "read"' \
    'permissions_jobs|.jobs.build.permissions.pages = "write"' \
    'permissions_jobs|.jobs.build.permissions.id-token = "write"' \
    'permissions_jobs|.jobs.confirm = {"permissions": {"actions": "read"}}' \
    'permissions_top|.permissions.pages = "write"' \
    'secrets|.jobs.build.steps[0].env.K = "${{ secrets.SUBSTITUTE_SIGNING_KEY }}"' \
    'secrets|.jobs.publish.steps[1].env.K = "${{ secrets.KERNEL_UPDATE_SIGNING_KEY }}"' \
    'environment|.jobs.build.environment = "substitutes"' \
    'environment|.jobs.publish.environment = "channel-updates"' \
    'no_publish|.jobs.publish.steps[1].run = "git push origin HEAD:master"'; do
    rule=${row%%|*} change=${row#*|}
    f=$(variant "$change") || return 1
    ! "wf_rule_$rule" "$f" kernel-newest-guix.yml >/dev/null ||
      { echo "$rule accepts: $change" >&2; bad=1; }
  done
  [[ "$bad" -eq 0 ]]
}

UPDATE_ENDED='{"workflows":["kernel-update"],"types":["completed"],"branches":["master"]}'

@test "CI-T430 the rules allow workflow_run to kernel-newest-guix.yml only, and only for kernel-update ending on master" {
  local good change name f bad=0
  good=$(variant ".on.workflow_run = $UPDATE_ENDED") || return 1
  run wf_check_all "$good" kernel-newest-guix.yml
  echo "$output"
  [[ "$status" -eq 0 && -z "$output" ]]
  for name in ci.yml kernel-build.yml kernel-update.yml build-spike.yml other.yml; do
    ! wf_rule_workflow_run "$good" "$name" >/dev/null ||
      { echo "$name may use workflow_run" >&2; bad=1; }
  done
  for change in \
    '.on.workflow_run = {"workflows": ["kernel-update"], "types": ["completed"]}' \
    '.on.workflow_run = {"workflows": ["kernel-update"], "branches": ["master"]}' \
    ".on.workflow_run = $UPDATE_ENDED | .on.workflow_run.branches = [\"**\"]" \
    ".on.workflow_run = $UPDATE_ENDED | .on.workflow_run.branches += [\"topic\"]" \
    ".on.workflow_run = $UPDATE_ENDED | .on.workflow_run.types = [\"requested\"]" \
    ".on.workflow_run = $UPDATE_ENDED | .on.workflow_run.types += [\"in_progress\"]" \
    ".on.workflow_run = $UPDATE_ENDED | .on.workflow_run.workflows = [\"ci\"]" \
    ".on.workflow_run = $UPDATE_ENDED | .on.workflow_run.workflows += [\"kernel-build\"]" \
    '.on = "workflow_run"' \
    '.on = ["push", "workflow_run"]'; do
    f=$(variant "$change") || return 1
    ! wf_rule_workflow_run "$f" kernel-newest-guix.yml >/dev/null ||
      { echo "accepted: $change" >&2; bad=1; }
  done
  [[ "$bad" -eq 0 ]]
}

@test "CI-T430 kernel-newest-guix.yml passes every rule, with the key in one step of publish only" {
  wf_need "$GUIXWF"
  run wf_check_all "$GUIXWF"
  echo "$output"
  [[ "$status" -eq 0 ]]
  [[ "$(wf_jq "$GUIXWF" '.jobs | keys | sort | join(" ")')" == "build check confirm publish" ]]
  [[ "$(wf_secret_refs "$GUIXWF" |
    jq -r '[.[] | "\(.path[1]) \(.path[4]) \(.value | gsub("[ ${}]"; ""))"] | join(",")')" == \
    "publish env secrets.SUBSTITUTE_SIGNING_KEY" ]]
  [[ "$(wf_jq "$GUIXWF" '.jobs.publish.environment
    | if type == "object" then .name else . end')" == substitutes ]]
}

@test "CI-T430 kernel-newest-guix.yml keeps no checkout token, overwrites its artifacts and uses nothing of the automatic updates" {
  wf_need "$GUIXWF"
  local out
  out=$(wf_jq "$GUIXWF" '.jobs | to_entries[] | .key as $j | .value.steps[]?
    | (select(.uses // "" | startswith("actions/checkout@"))
       | select(.with["persist-credentials"] | . != false and . != "false")
       | "job \($j): the checkout keeps its token"),
      (select(.uses // "" | startswith("actions/upload-artifact@"))
       | select(.with.overwrite | . != true and . != "true")
       | "job \($j): \(.with.name) is not overwritten")')
  [[ -z "$out" ]] || { echo "$out" >&2; return 1; }
  run command grep -E 'KERNEL_UPDATE|channel-updates' "$GUIXWF"
  echo "$output"
  [[ "$status" -eq 1 ]]
}

# ------------------------------------------------------------------ CI-T431

@test "CI-T431 it runs every six hours, by hand and when kernel-update ends on master, and on nothing else" {
  wf_need "$GUIXWF"
  [[ "$(wf_triggers "$GUIXWF" | sort | paste -sd ' ')" == \
    "schedule workflow_dispatch workflow_run" ]]
  # one time a minute M, every sixth hour, every day
  [[ "$(wf_jq "$GUIXWF" '.on.schedule | length == 1
    and (.[0].cron | split(" ")
         | length == 5 and (.[0] | test("^[0-9]{1,2}$")) and .[2:] == ["*", "*", "*"]
           and (.[1] | . == "*/6" or
                  (split(",") | map(tonumber? // -100)
                   | length == 4 and .[0] >= 0 and .[0] < 6
                     and . == [range(.[0]; 24; 6)])))')" == true ]]
  [[ "$(wf_jq "$GUIXWF" '.on.workflow_dispatch // {} | has("inputs")')" == false ]]
  [[ "$(wf_jq "$GUIXWF" -c '.on.workflow_run')" == "$(jq -c . <<<"$UPDATE_ENDED")" ]]
  # the name it waits for is that workflow's
  [[ "$(wf_jq "$WF_DIR/kernel-update.yml" '.name')" == kernel-update ]]
}

@test "CI-T431 nothing of the run that started it is used" {
  wf_need "$GUIXWF"
  run command grep -nE 'github\.event([^_]|$)|github\[|GITHUB_EVENT_PATH|run[-_]id' "$GUIXWF"
  echo "$output"
  [[ "$status" -eq 1 ]]
  [[ "$(wf_jq "$GUIXWF" '[.jobs[].steps[]
    | select(.uses // "" | startswith("actions/download-artifact@"))
    | .with | select(has("repository") or has("github-token") or has("pattern"))]
    | length')" == 0 ]]
}

@test "CI-T431 a start by a kernel-update run that failed does what a scheduled one does" {
  start
  ng_site "$NG_PINNED"
  SIM_EVENT_NAME=workflow_run
  SIM_EVENT=$(jq -n --arg sha "$(printf 'f%.0s' {1..40})" '{workflow_run: {conclusion: "failure",
    status: "completed", id: 99, head_sha: $sha, head_branch: "master", name: "kernel-update"}}')
  ng_run
  assert_results check:success build:success confirm:success publish:success
  [[ "$(ng_listed)" == "$(ng_hash "$NG_NEWEST") $(ng_hash "$NG_PINNED")" ]]
}

# Guix's master moves on.
move_guix() { echo "$NG_LATER" >"$SIM/newest-commit"; }

@test "CI-T431 Guix's newest commit is asked for once, and every later job uses that one" {
  start
  SIM_AFTER_JOB=check SIM_AFTER_HOOK=move_guix
  ng_run
  assert_results check:success build:success confirm:success publish:success
  [[ "$(ng_calls ls-remote | wc -l)" -eq 1 ]] || { sim_dump; return 1; }
  [[ "$(ng_calls time-machine | cut -f2 | sort -u)" == "$NG_NEWEST" ]] || { sim_dump; return 1; }
  [[ "$(ng_calls time-machine | cut -f1 | sort -u | paste -sd ' ')" == \
    "build check confirm publish" ]] || { sim_dump; return 1; }
}

@test "CI-T431 every job checks out the commit the run started with" {
  wf_need "$GUIXWF"
  [[ "$(wf_jq "$GUIXWF" '[.jobs[].steps[] | select(.uses // "" | startswith("actions/checkout@"))
    | .with.ref // "${{ github.sha }}" | tostring | gsub("[ ]"; "")
    | select(. != "${{github.sha}}")] | length')" == 0 ]]
}

@test "CI-T431 a newest Guix that does not authenticate fails the run and nothing is built with it" {
  start
  SIM_UNAUTHENTIC=1
  ng_run
  assert_results check:failure build:skipped confirm:skipped publish:skipped
  no_calls compute kernel-build sign-site deploy
}

@test "CI-T431 a Guix server that cannot be reached fails the run and nothing is built" {
  start
  SIM_LSREMOTE_FAIL=1
  ng_run
  assert_results check:failure build:skipped confirm:skipped publish:skipped
  no_calls kernel-build deploy
}

# ------------------------------------------------------------------ CI-T432

# assert_nothing_to_do: a green run that built and published nothing.
assert_nothing_to_do() {
  local before
  before=$(ng_snapshot)
  ng_run
  assert_results check:success build:skipped confirm:skipped publish:skipped
  # it did ask the newest Guix
  [[ "$(ng_calls compute | cut -f1,2)" == "check"$'\t'"$NG_NEWEST" ]] || { sim_dump; return 1; }
  no_calls kernel-build sign-site deploy
  [[ "$(ng_snapshot)" == "$before" ]]
}

@test "CI-T432 when the newest Guix did not change the recipe, nothing is built or published and the run is green" {
  start
  SIM_RECIPE=same
  ng_site "$NG_PINNED"
  assert_nothing_to_do
}

@test "CI-T432 when the site already offers the newest Guix's path, nothing is built or published" {
  start
  ng_site "$NG_NEWEST" "$NG_PINNED"
  assert_nothing_to_do
}

# ------------------------------------------------------------------ CI-T433

# line_of JOB EVENT: the number of its first record.
line_of() { awk -F '\t' -v j="$1" -v e="$2" '$1 == j && $2 == e { print NR; exit }' "$SIM/log"; }

@test "CI-T433 a path the site lacks is built, confirmed and published with the newest Guix, besides the pinned kernel" {
  start
  ng_site "$NG_PINNED"
  local previous
  previous=$(cat "$SIM/live/$(ng_hash "$NG_PINNED").narinfo")
  ng_run
  assert_results check:success build:success confirm:success publish:success

  local built confirmed signed deployed
  built=$(line_of build kernel-build)
  confirmed=$(line_of confirm kernel-build)
  signed=$(line_of publish sign-site)
  deployed=$(line_of publish deploy)
  [[ -n "$built" && -n "$confirmed" && -n "$signed" && -n "$deployed" ]] || { sim_dump; return 1; }
  ((built < confirmed && confirmed < signed && signed < deployed))
  # both builds, by the newest Guix
  [[ "$(ng_calls kernel-build | cut -f2 | sort -u)" == "$NG_NEWEST" ]]
  [[ "$(ng_calls kernel-build | cut -f1 | sort -u | paste -sd ' ')" == "build confirm" ]]

  [[ "$(ng_listed)" == "$(ng_hash "$NG_NEWEST") $(ng_hash "$NG_PINNED")" ]] || { sim_dump; return 1; }
  command grep -qxF "StorePath: $(ng_path "$NG_NEWEST")" "$SIM/live/$(ng_hash "$NG_NEWEST").narinfo"
  [[ "$(cat "$SIM/live/$(ng_hash "$NG_PINNED").narinfo")" == "$previous" ]]

  # the next day there is nothing to do
  : >"$SIM/log"
  ng_run
  assert_results check:success build:skipped publish:skipped
  no_calls kernel-build deploy
}

@test "CI-T433 build checks and boots the newest Guix's kernel, emulated, and exports that one" {
  start
  ng_run
  assert_results build:success publish:success
  local kernel checked booted exported
  kernel=$(ng_path "$NG_NEWEST")
  [[ "$(ng_calls post-build | cut -f1,3)" == "build"$'\t'"$kernel" ]] || { sim_dump; return 1; }
  [[ "$(ng_calls boot | cut -f1,3)" == "build"$'\t'"tcg $kernel" ]] || { sim_dump; return 1; }
  # what was exported is what the site got
  command grep -qxF "StorePath: $kernel" "$SIM/live/$(ng_hash "$NG_NEWEST").narinfo"
  checked=$(line_of build post-build)
  booted=$(line_of build boot)
  exported=$(line_of build export)
  [[ -n "$checked" && -n "$booted" && -n "$exported" ]] || { sim_dump; return 1; }
  ((checked < booted && booted < exported))
}

@test "CI-T426 on a site full of this version the publication drops a kernel of an older Guix, never the pinned one's" {
  start
  local a b c d
  a=$(printf 'a%.0s' {1..40}) b=$(printf 'b%.0s' {1..40})
  c=$(printf 'c%.0s' {1..40}) d=$(printf 'd%.0s' {1..40})
  # newest first: the pinned Guix's kernel is the oldest
  ng_site "$a" "$b" "$c" "$d" "$NG_PINNED"
  ng_run
  assert_results publish:success
  [[ "$(ng_listed)" == "$(ng_hash "$NG_NEWEST") $(ng_hash "$a") $(ng_hash "$b") $(ng_hash "$c") $(ng_hash "$NG_PINNED")" ]] ||
    { echo "listed: $(ng_listed)" >&2; sim_dump; return 1; }
}

@test "CI-T433 a run on another branch publishes nothing and gives no step the key" {
  start
  ng_site "$NG_PINNED"
  SIM_EVENT_REF=refs/heads/topic
  local before
  before=$(ng_snapshot)
  ng_run
  assert_results confirm:skipped publish:skipped
  no_calls sign-site deploy
  [[ "$(ng_snapshot)" == "$before" ]]
}

@test "CI-T433 no job changes the repository" {
  start
  ng_run
  assert_results publish:success
  no_calls refs-changed
}

# ------------------------------------------------------------------ CI-T434

# assert_in_doubt: the check fails, and nothing is built or published.
assert_in_doubt() {
  local before
  before=$(ng_snapshot)
  ng_run
  assert_results check:failure build:skipped confirm:skipped publish:skipped
  no_calls kernel-build sign-site deploy
  [[ "$(ng_snapshot)" == "$before" ]]
  # the failure is the site's: the path was computed
  [[ -n "$(ng_calls compute)" ]] || { sim_dump; return 1; }
}

@test "CI-T434 a site that cannot be reached fails the run instead of building" {
  start
  ng_site "$NG_PINNED"
  SIM_SITE_STATUS=000
  assert_in_doubt
}

@test "CI-T434 a site that answers with an error other than not found fails the run instead of building" {
  local status
  for status in 500 503 429 403; do
    echo "status $status"
    start
    ng_site "$NG_PINNED"
    SIM_SITE_STATUS=$status
    assert_in_doubt
  done
}

@test "CI-T434 an answer that is not the narinfo of that path fails the run instead of building" {
  local answer narinfo
  for answer in empty html other-path; do
    echo "answer: $answer"
    start
    ng_site "$NG_PINNED"
    narinfo="$SIM/live/$(ng_hash "$NG_NEWEST").narinfo"
    case $answer in
      empty) : >"$narinfo" ;;
      html) echo '<html><body>Sign in to this network</body></html>' >"$narinfo" ;;
      other-path) cp "$SIM/live/$(ng_hash "$NG_PINNED").narinfo" "$narinfo" ;;
    esac
    assert_in_doubt
  done
}

# ------------------------------------------------------------------ CI-T435

# nothing_published JOB: a run in which JOB fails leaves the site as it was.
nothing_published() {
  local before
  before=$(ng_snapshot)
  ng_run
  assert_results "$1:failure"
  no_calls sign-site deploy
  [[ "$(ng_snapshot)" == "$before" ]]
}

@test "CI-T435 a kernel that does not build with the newest Guix fails the run and the site does not change" {
  start
  ng_site "$NG_PINNED"
  SIM_BUILD_FAILS=build
  nothing_published build
  assert_results confirm:skipped publish:skipped
}

@test "CI-T435 a second build with another hash publishes nothing" {
  start
  ng_site "$NG_PINNED"
  SIM_IRREPRODUCIBLE=confirm
  nothing_published confirm
  assert_results build:success publish:skipped
  # it was a second build with the same Guix, not a refusal to try
  [[ "$(ng_calls kernel-build | cut -f1,2 | tail -n 1)" == "confirm"$'\t'"$NG_NEWEST" ]]
}

@test "CI-T435 a confirmation whose build fails publishes nothing" {
  start
  ng_site "$NG_PINNED"
  SIM_BUILD_FAILS=confirm
  nothing_published confirm
  assert_results publish:skipped
}

@test "CI-T435 a kernel that fails the post-build checks or does not boot is not exported or published" {
  local broken
  for broken in post-build boot-check boot-runner; do
    echo "$broken"
    start
    ng_site "$NG_PINNED"
    case $broken in
      post-build) SIM_POSTBUILD=1 ;;
      boot-check) SIM_BOOT=1 ;;
      boot-runner) SIM_BOOT=2 ;;
    esac
    nothing_published build
    assert_results confirm:skipped publish:skipped
    no_calls export
  done
}

# Replace the hash in the description of the kernel artifact.
forge_description() {
  local f found=0
  while IFS= read -r f; do
    jq '.nar_hash = "sha256:" + ("1" * 52)' "$f" >"$f.new" && mv "$f.new" "$f" || return 1
    found=1
  done < <(find "$SIM/artifacts" -type f -name kernel.json)
  ((found)) || { echo "no description in the artifacts" >&2; return 1; }
}

@test "CI-T435 publish signs only the hash that confirm reported, whatever the artifact says afterwards" {
  start
  ng_site "$NG_PINNED"
  SIM_AFTER_JOB=confirm SIM_AFTER_HOOK=forge_description
  nothing_published publish
  assert_results confirm:success
}

@test "CI-T435 no job or step runs after a failed one, except to upload results" {
  wf_need "$GUIXWF"
  local out
  out=$(wf_jq "$GUIXWF" '
    def status: "(always|failure|cancelled)\\s*\\(";
    .jobs | to_entries[] | .key as $j | .value
    | (select(.if // "" | tostring | test(status)) | "job \($j): runs whatever happened"),
      (select(has("continue-on-error")) | "job \($j): continue-on-error"),
      (.steps[]
       | (select(has("continue-on-error")) | "job \($j): a step has continue-on-error"),
         (select((.if // "" | tostring | test(status))
                 and (.uses // "" | startswith("actions/upload-artifact@") | not))
          | "job \($j): a step runs after a failure"))')
  [[ -z "$out" ]] || { echo "$out" >&2; return 1; }
}

# ------------------------------------------------------------------ CI-T436

@test "CI-T436 the job with the key builds nothing and authenticates the channel before it signs" {
  start
  ng_run
  assert_results publish:success
  [[ -z "$({ ng_calls kernel-build; ng_calls verify; ng_calls export; } |
    awk -F '\t' '$1 == "publish"')" ]] || { sim_dump; return 1; }
  local auth sign
  auth=$(line_of publish authenticate)
  sign=$(line_of publish sign-site)
  [[ -n "$auth" && -n "$sign" ]] || { sim_dump; return 1; }
  ((auth < sign))
  [[ "$(wf_jq "$GUIXWF" '.jobs.publish.steps
    | (map(.run // "" | test("authenticate-channel\\.sh")) | index(true)) as $auth
    | (map([.env // {} | .[] | tostring | test("SUBSTITUTE_SIGNING_KEY")] | any)
       | index(true)) as $key
    | $auth != null and $key != null and $auth < $key')" == true ]]
}

@test "CI-T436 the key reaches the site script as a private file and is deleted" {
  start
  ng_run
  assert_results publish:success
  local path
  path=$(cat "$SIM/rec/site.path")
  [[ "$(cat "$SIM/rec/site.mode")" =~ ^[46]00$ ]]
  command grep -q "$SIM_SITE_MARKER" "$SIM/rec/site.content"
  [[ "$path" == "$SIM/jobs/publish/temp/"* ]]
  [[ ! -e "$path" ]]
  run command grep -rl "$SIM_SITE_MARKER" "$SIM/jobs" "$SIM/artifacts" "$SIM/live" \
    "$SIM/steps.log" "$SIM/log"
  [[ "$status" -eq 1 ]] || { echo "the key is left in: $output" >&2; return 1; }
}

# ------------------------------------------------------------------ CI-T447
# The newest Guix is downloaded before the key file exists. "site-key-step" is
# the simulator's record of the step that is given the substitute key.

@test "CI-T447 publish has fetched and run the newest Guix before the step that is given the key" {
  start
  SIM_AFTER_JOB=check SIM_AFTER_HOOK=move_guix
  ng_run
  assert_results publish:success
  local ran keyed
  ran=$(line_of publish time-machine)
  keyed=$(line_of publish site-key-step)
  [[ -n "$ran" && -n "$keyed" ]] || { sim_dump; return 1; }
  ((ran < keyed)) || { sim_dump; return 1; }
  # the one the check job resolved
  [[ "$(sed -n "${ran}p" "$SIM/log" | cut -f3)" == "$NG_NEWEST" ]]
}

# The newest Guix stops authenticating.
spoil_guix() { SIM_UNAUTHENTIC=1; }

@test "CI-T447 when publish cannot run the newest Guix, no step is given the key" {
  start
  ng_site "$NG_PINNED"
  SIM_AFTER_JOB=confirm SIM_AFTER_HOOK=spoil_guix
  nothing_published publish
  assert_results confirm:success
  no_calls site-key-step
}

@test "CI-T447 the step with the key still signs with the pinned Guix on PATH" {
  start
  ng_run
  assert_results publish:success
  [[ "$(ng_calls sign-site | cut -f1,2)" == "publish"$'\t'"$NG_PINNED" ]] || { sim_dump; return 1; }
}

# ------------------------------------------------------------------ CI-T437

@test "CI-T437 publication shares the group kernel-substitute-site with kernel-build.yml and cancels nothing" {
  wf_need "$GUIXWF"
  local q='.jobs.publish.concurrency | [.group, .["cancel-in-progress"]] | tojson'
  [[ "$(wf_jq "$GUIXWF" "$q")" == '["kernel-substitute-site",false]' ]]
  [[ "$(wf_jq "$GUIXWF" "$q")" == "$(wf_jq "$KBUILD" "$q")" ]]
  # nothing of the whole workflow may hold that group or cancel a publication
  [[ "$(wf_jq "$GUIXWF" '(.concurrency // {} | if type == "string" then {group: .} else . end)
    | .group != "kernel-substitute-site" and (.["cancel-in-progress"] // false) == false')" == true ]]
}
