#!/usr/bin/env bats
# kernel-update.yml, the automatic kernel update (CI-T400 to CI-T408): its
# shape, and whole runs of it on this machine (tests/fixtures/workflows/sim):
# a throwaway repository, stand-ins for what needs Guix, the network or hours,
# and the real pick, commit, advance and report scripts. WF_DIR overrides
# .github/workflows.

# The jq programs are single-quoted on purpose; bats runs each test in a
# subshell. The SIM_* settings are read by sim_run.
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
  common_setup
  UPDATE="$WF_DIR/kernel-update.yml"
  RUN_URL=https://github.com/owner/repo/actions/runs/4242
  wf_need "$UPDATE"
}

teardown() {
  common_teardown
}

JOBS="plan prepare commit test build confirm publish advance report"

# The jq definitions of the graph: a job's direct needs, and all it waits for.
NEEDS='
  def needs($j): .jobs[$j].needs // [] | if type == "string" then [.] else . end;
  def ancestors($j): . as $w
    | [needs($j)[] as $n | $n, ($w | ancestors($n)[])] | unique;'

# run_update: one run that the sim could carry out to the end.
run_update() {
  sim_run || { sim_dump; return 1; }
}

# assert_results JOB:RESULT...
assert_results() {
  local row bad=0
  for row in "$@"; do
    [[ "$(sim_result "${row%:*}")" == "${row#*:}" ]] || {
      echo "job ${row%:*}: $(sim_result "${row%:*}"), want ${row#*:}" >&2
      bad=1
    }
  done
  ((bad == 0)) || { sim_dump >&2; return 1; }
}

# The commit of the bot that a run made: a child of the base, from the bundle.
bot_commit() {
  local heads
  heads=$(sim_heads_of test)
  [[ "$heads" =~ ^[0-9a-f]{40}$ && "$heads" != "$SIM_BASE" ]] || {
    echo "job test did not run at one new commit: '$heads'" >&2
    sim_dump >&2
    return 1
  }
  echo "$heads"
}

# The arguments of the report calls of that kind, one call a line.
reports() { sim_calls report-kernel-update | cut -f3 | command grep "^$1" || true; }

open_titles() { awk -F '\t' '$1 == "open" { print $3 }' "$SIM/issues.tsv"; }
body_of() {
  awk -F '\t' -v t="$1" '$3 == t { print $5 }' "$SIM/issues.tsv" | sed 's/\\n/\n/g'
}

assert_master_unchanged() {
  [[ "$(sim_master)" == "$SIM_BASE" ]] || {
    echo "master moved" >&2
    sim_dump >&2
    return 1
  }
}

# only_reports LINE...: the report script was asked for exactly these, apart
# from the list of failed versions that plan asks for.
only_reports() {
  local got want
  got=$(sim_calls report-kernel-update | cut -f3 | command grep -v '^failed$' | sort || true)
  want=$(printf '%s\n' "$@" | sort)
  [[ "$got" == "$want" ]] || {
    printf -- '--- want reports\n%s\n--- got\n%s\n' "$want" "$got" >&2
    sim_dump >&2
    return 1
  }
}

# ---------------------------------------------------------------- CI-T399b

@test "CI-T399b the build job boots the kernel it built, emulated, after its checks and before export" {
  sim_new
  run_update
  assert_results build:success publish:success
  [[ "$(sim_calls boot | wc -l)" -eq 1 ]] || { sim_dump; return 1; }
  # without KVM, on the bot's commit, with this build's own output
  [[ "$(sim_calls boot | cut -f1,2)" == "build"$'\t'"$(bot_commit)" ]]
  [[ "$(sim_calls boot | cut -f3)" == \
    "tcg /gnu/store/"*-linux-thinkpad-p14s-gen1-amd-7.3.12 ]]
  local checked booted exported
  checked=$(awk -F '\t' '$1 == "build" && $2 == "stage" && $4 == "post-build" { print NR }' "$SIM/log")
  booted=$(line_of build boot)
  exported=$(line_of build export)
  [[ -n "$checked" && -n "$booted" && -n "$exported" ]] || { sim_dump; return 1; }
  ((checked < booted && booted < exported))
}

@test "CI-T399b a kernel that does not boot is not published, and is reported for build" {
  local status
  # a failed check, and a runner that could not start
  for status in 1 2; do
    sim_new
    SIM_BOOT=$status
    run_update
    assert_results build:failure confirm:skipped publish:skipped advance:skipped \
      report:success
    [[ "$(sim_calls boot | wc -l)" -eq 1 ]] || { sim_dump; return 1; }
    [[ -z "$(sim_calls sign-site)$(sim_calls deploy)" ]]
    assert_master_unchanged
    only_reports "stopped 7.3.12 build $RUN_URL maintained"
  done
}

@test "CI-T399b the build job has time for the boot on top of the build" {
  local today
  today=$(wf_jq "$WF_DIR/kernel-build.yml" '.jobs.build["timeout-minutes"]')
  # the job has it, and a limit on the boot's own step leaves it too; the upper
  # bound is the rule of every workflow (CI-T400)
  [[ "$(wf_jq "$UPDATE" '.jobs.build
    | .["timeout-minutes"] >= '"$((today + 30))"'
      and all(.steps[]
        | select([.run // "", (.env // {} | keys[])] | any(test("VM_A_|run-level-a|boot")));
        .["timeout-minutes"] // 30 | . >= 30)')" == true ]] ||
    { echo "kernel-build.yml gives its build $today minutes" >&2; return 1; }
}

# ---------------------------------------------------------------- CI-T400

@test "CI-T400 kernel-update.yml passes every workflow rule, with the jobs of the design" {
  run wf_check_all "$UPDATE"
  echo "$output"
  [[ "$status" -eq 0 ]]
  [[ "$(wf_jq "$UPDATE" '.jobs | keys | sort | join(" ")')" == \
    "$(tr ' ' '\n' <<<"$JOBS" | sort | paste -sd ' ')" ]]
}

@test "CI-T400 advance writes contents, report writes issues and plan reads them" {
  [[ "$(wf_jq "$UPDATE" '.jobs.advance.permissions.contents')" == write ]]
  [[ "$(wf_jq "$UPDATE" '.jobs.report.permissions.issues')" == write ]]
  [[ "$(wf_jq "$UPDATE" '.jobs.plan.permissions.issues')" == read ]]
}

@test "CI-T400 the bot's key is in one step of commit and the substitute key in one of publish" {
  local refs
  refs=$(wf_secret_refs "$UPDATE")
  [[ "$(jq -r '[.[] | "\(.path[1]) \(.path[4]) \(.value | gsub("[ ${}]"; ""))"]
    | sort | join(",")' <<<"$refs")" == \
    "commit env secrets.KERNEL_UPDATE_SIGNING_KEY,publish env secrets.SUBSTITUTE_SIGNING_KEY" ]]
  [[ "$(wf_jq "$UPDATE" '[.jobs.commit, .jobs.publish | .environment
    | if type == "object" then .name else . end] | join(" ")')" == "channel-updates substitutes" ]]
}

@test "CI-T400 a re-run of failed jobs replaces the artifacts of an earlier attempt" {
  local file out
  for file in "$UPDATE" "$WF_DIR/kernel-build.yml"; do
    [[ "$(wf_jq "$file" '[.jobs[].steps[]?
      | select(.uses // "" | startswith("actions/upload-artifact@"))] | length')" -ge 1 ]]
    out=$(wf_jq "$file" '.jobs | to_entries[] | .key as $j | .value.steps[]?
      | select(.uses // "" | startswith("actions/upload-artifact@"))
      | select(.with.overwrite | . != true and . != "true")
      | "job \($j): \(.with.name) is not overwritten"')
    [[ -z "$out" ]] || { echo "${file##*/}: $out" >&2; return 1; }
  done
}

# ---------------------------------------------------------------- CI-T401

@test "CI-T401 only commit runs the signing script, only advance the pushing one, and only there does a ref change" {
  run command grep -lE 'commit-kernel-update|advance-channel' \
    <(for f in "$WF_DIR"/*.yml; do
      [[ "${f##*/}" == kernel-update.yml ]] || wf_jq "$f" '.jobs[].steps[]?.run // empty'
    done)
  [[ "$status" -eq 1 ]]
  run wf_rule_no_publish "$UPDATE"
  echo "$output"
  [[ "$status" -eq 0 ]]
  # no other script of the repository, a new helper included, signs or pushes
  local f bad=0
  while IFS= read -r f; do
    case "${f##*/}" in
      commit-kernel-update.sh | advance-channel.sh) continue ;;
    esac
    ! command grep -vE '^[[:space:]]*#' "$f" |
      command grep -E '(commit-kernel-update|advance-channel)\.sh|git([[:space:]]+-[Cc][[:space:]]+[^[:space:]]+)*[[:space:]]+(push|send-pack)([[:space:]]|$)' ||
      { echo "$f signs or pushes" >&2; bad=1; }
  done < <(find "$REPO_ROOT/scripts" "$REPO_ROOT/ci" -type f -name '*.sh')
  [[ "$bad" -eq 0 ]]
  sim_new
  run_update
  [[ "$(sim_jobs_that commit-kernel-update)" == commit ]]
  [[ "$(sim_jobs_that advance-channel)" == advance ]]
  [[ "$(sim_jobs_that refs-changed)" == advance ]]
}

# ---------------------------------------------------------------- CI-T402

@test "CI-T402 it runs once a day and by hand, and on nothing else" {
  [[ "$(wf_triggers "$UPDATE" | sort | paste -sd ' ')" == "schedule workflow_dispatch" ]]
  [[ "$(wf_jq "$UPDATE" '.on.schedule | length == 1
    and (.[0].cron | test("^[0-9]{1,2} [0-9]{1,2} \\* \\* \\*$"))')" == true ]]
  [[ "$(wf_jq "$UPDATE" '.on.workflow_dispatch // {} | has("inputs")')" == false ]]
}

@test "CI-T402 one update runs at a time and a running one is never cancelled" {
  [[ "$(wf_jq "$UPDATE" '.concurrency
    | if type == "string" then {group: .} else . end
    | (.group // "" | length > 0 and (contains("${{") | not)
        and . != "kernel-substitute-site")
      and (.["cancel-in-progress"] // false) == false')" == true ]]
}

@test "CI-T402 a run on another branch runs no script" {
  sim_new
  SIM_EVENT_REF=refs/heads/topic
  run_update
  [[ -z "$(command grep -v $'\tcheckout\t' "$SIM/log" || true)" ]] || { sim_dump; return 1; }
  assert_master_unchanged
}

@test "CI-T402 a repository variable pauses the whole workflow, the report included" {
  local names
  names=$(wf_json "$UPDATE" | jq -r '[.. | strings | scan("vars\\.[A-Za-z_][A-Za-z0-9_]*")]
    | unique | join(" ")')
  [[ "$names" =~ ^vars\.[A-Za-z_][A-Za-z0-9_]*$ ]] ||
    { echo "want one repository variable, got '$names'" >&2; return 1; }
  sim_new
  SIM_VARS=$(jq -n --arg n "${names#vars.}" '{($n): "true"}')
  sim_add_issue 1 "linux 7.3.11 update stopped"
  run_update
  [[ ! -s "$SIM/log" ]] || { sim_dump; return 1; }
  [[ "$(open_titles)" == "linux 7.3.11 update stopped" ]]
  assert_master_unchanged
}

# ---------------------------------------------------------------- CI-T403

@test "CI-T403 the jobs wait for each other in the order of the design" {
  local out
  out=$(wf_json "$UPDATE" | jq -r "$NEEDS"'
    . as $w
    | {prepare: ["plan"], commit: ["prepare"], test: ["commit"],
       build: ["commit"], confirm: ["build"], publish: ["test", "confirm"],
       advance: ["plan", "prepare", "commit", "test", "build", "confirm",
                 "publish"],
       report: ["plan", "prepare", "commit", "test", "build", "confirm",
                "publish", "advance"]}
    | to_entries[] | .key as $j | .value[] as $n
    | select($w | ancestors($j) | index($n) == null) | "\($j) is not after \($n)"')
  [[ -z "$out" ]] || { echo "$out" >&2; return 1; }
}

@test "CI-T403 only report runs after a failure, and no failure is passed over" {
  local out
  out=$(wf_jq "$UPDATE" '
    def status: "(always|failure|cancelled)\\s*\\(";
    (.jobs | to_entries[] | .key as $j | .value
     | (select($j != "report" and (.if // "" | tostring | test(status)))
        | "job \($j): runs whatever happened before it"),
       (select(has("continue-on-error")) | "job \($j): continue-on-error"),
       (.steps[]
        | (select(has("continue-on-error")) | "job \($j): a step has continue-on-error"),
          (select($j != "report" and (.if // "" | tostring | test(status))
                  and (.uses // "" | startswith("actions/upload-artifact@") | not))
           | "job \($j): a step other than an upload runs after a failure")))')
  [[ -z "$out" ]] || { echo "$out" >&2; return 1; }
}

@test "CI-T403 publish deploys one at a time, sharing the site with kernel-build.yml" {
  local q='.jobs.publish.concurrency | [.group, .["cancel-in-progress"]] | tojson'
  [[ "$(wf_jq "$UPDATE" "$q")" == "$(wf_jq "$WF_DIR/kernel-build.yml" "$q")" ]]
}

# fails_at JOB NOT_RUN...: a run in which JOB fails leaves master alone, and the
# jobs NOT_RUN are skipped.
fails_at() {
  local job=$1 next
  shift
  sim_new
  SIM_FAIL=$job
  run_update
  assert_results "$job:failure" report:success
  for next in "$@"; do assert_results "$next:skipped"; done
  assert_master_unchanged
}

@test "CI-T403 a failed plan, prepare or commit stops everything after it" {
  fails_at plan prepare commit test build confirm publish advance
  fails_at prepare commit test build confirm publish advance
  fails_at commit test build confirm publish advance
}

@test "CI-T403 a failed test, build or confirmation publishes nothing and leaves master alone" {
  local job
  for job in test build confirm; do
    fails_at "$job" publish advance
    [[ -z "$(sim_calls deploy)" ]]
    [[ -z "$(sim_calls sign-site)" ]]
  done
}

@test "CI-T403 a publish that failed, or was cancelled while waiting, does not advance master" {
  fails_at publish advance
  [[ -z "$(sim_calls deploy)" ]]
  sim_new
  SIM_CANCEL=publish
  run_update
  assert_results confirm:success publish:cancelled advance:skipped report:success
  assert_master_unchanged
}

# ---------------------------------------------------------------- CI-T404

@test "CI-T404 a whole run advances master to the bot's commit, which every later job ran at" {
  sim_new
  run_update
  assert_results plan:success prepare:success commit:success test:success \
    build:success confirm:success publish:success advance:success report:success
  local commit job
  commit=$(bot_commit)
  [[ "$(sim_master)" == "$commit" ]]
  [[ "$(git -C "$SIM_ORIGIN" rev-list --parents -n 1 "$commit")" == "$commit $SIM_BASE" ]]
  for job in test build confirm publish; do
    [[ "$(sim_heads_of "$job")" == "$commit" ]] ||
      { echo "$job ran at $(sim_heads_of "$job")" >&2; sim_dump; return 1; }
  done
  for job in plan prepare commit; do
    [[ "$(sim_heads_of "$job")" == "$SIM_BASE" ]]
  done
  [[ "$(sim_calls advance-channel | cut -f3)" == *" $commit "* ]]
  # every stage of tests, and the build with its checks of the kernel's source
  [[ "$(sim_calls stage | awk -F '\t' '$1 == "test" { print $3 }' | paste -sd ' ')" == \
    "unit integration slow" ]]
  [[ "$(sim_calls stage | awk -F '\t' '$1 == "build" { print $3 }' | paste -sd ' ')" == \
    "build post-build" ]]
}

@test "CI-T404 every checkout after plan is of the one base commit that plan fixed" {
  local out
  out=$(wf_jq "$UPDATE" '
    def checkouts: .jobs | to_entries[] | select(.key != "plan") | .key as $j
      | .value.steps[] | select(.uses // "" | startswith("actions/checkout@"))
      | {job: $j, ref: (.with.ref // "" | tostring | gsub("[ ]"; ""))};
    def base: "needs\\.plan\\.outputs\\.[A-Za-z0-9_-]+";
    ([checkouts | .ref | scan(base)] | unique) as $bases
    | (select(($bases | length) != 1) | "not one base: \($bases | join(" "))"),
      (checkouts
       | . as $c | select($c.ref | test(if $c.job == "report"
           then "^\\$\\{\\{(\(base)(\\|\\|github\\.sha)?|github\\.sha)\\}\\}$"
           else "^\\$\\{\\{\(base)\\}\\}$" end) | not)
       | "job \(.job): checks out \(if .ref == "" then "the default ref" else .ref end)")')
  [[ -z "$out" ]] || { echo "$out" >&2; return 1; }
  [[ "$(wf_jq "$UPDATE" '[.jobs.plan.steps[] | select(.uses // "" | startswith("actions/checkout@"))
    | .with.ref // "" | tostring | gsub("[ ]"; "")
    | select(IN("", "master", "refs/heads/master", "${{github.sha}}") | not)] | length')" == 0 ]]
}

move_master() {
  git -C "$SIM/seed" commit -q --allow-empty -m "somebody else" &&
    git -C "$SIM/seed" push -q "$SIM_ORIGIN" HEAD:master
}

@test "CI-T404 a push to master during the run changes no job's commit and is not overwritten" {
  sim_new
  export GIT_AUTHOR_NAME=other GIT_AUTHOR_EMAIL=other@example.invalid
  export GIT_COMMITTER_NAME=other GIT_COMMITTER_EMAIL=other@example.invalid
  SIM_AFTER_JOB=plan SIM_AFTER_HOOK=move_master
  run_update
  assert_results prepare:success commit:success test:success build:success \
    confirm:success publish:success advance:failure report:success
  local other
  bot_commit >/dev/null
  other=$(git -C "$SIM/seed" rev-parse HEAD)
  [[ "$(sim_heads_of commit)" == "$SIM_BASE" ]]
  [[ "$(sim_master)" == "$other" ]]
}

# Replace the bundle that commit handed over with one of another commit.
swap_bundle() {
  local f found=0 work="$SIM/swap"
  git clone -q "$SIM_ORIGIN" "$work"
  sim_git -C "$work" commit -q --allow-empty -m foreign
  SIM_FOREIGN=$(git -C "$work" rev-parse HEAD)
  git -C "$work" update-ref refs/heads/kernel-update HEAD
  git -C "$work" bundle create -q "$SIM/foreign.bundle" refs/heads/kernel-update "^$SIM_BASE"
  while IFS= read -r f; do
    if git -C "$work" bundle list-heads "$f" >/dev/null 2>&1; then
      cp "$SIM/foreign.bundle" "$f"
      found=1
    fi
  done < <(find "$SIM/artifacts" -type f)
  ((found)) || { echo "commit uploaded no bundle" >&2; return 1; }
}

@test "CI-T404 a bundle that holds another commit than commit's is not run" {
  sim_new
  SIM_AFTER_JOB=commit SIM_AFTER_HOOK=swap_bundle
  run_update
  assert_results commit:success test:failure build:failure publish:skipped \
    advance:skipped
  run ! command grep -F "$SIM_FOREIGN" "$SIM/log"
  assert_master_unchanged
}

# ---------------------------------------------------------------- CI-T405

@test "CI-T405 the jobs with a key build and test nothing" {
  sim_new
  run_update
  assert_results publish:success advance:success
  local event
  for event in verify stage export prepare update-linux guix; do
    [[ -z "$(sim_calls "$event" | awk -F '\t' '$1 == "commit" || $1 == "publish"')" ]] ||
      { echo "a job with a key ran $event" >&2; sim_dump; return 1; }
  done
  [[ "$(wf_jq "$UPDATE" '[.jobs.commit, .jobs.publish | .steps[].run // empty
    | select(test("verify\\.sh|guix\\s+build|update-linux\\.sh|prepare-kernel-update"))]
    | length')" == 0 ]]
}

@test "CI-T405 the jobs that build have no key and keep no checkout token" {
  local out
  out=$(wf_jq "$UPDATE" '
    ("prepare", "test", "build", "confirm") as $j | .jobs[$j]
    | (select(has("environment")) | "job \($j): has an environment"),
      (select([.. | strings | test("secrets\\.(?!GITHUB_TOKEN)")] | any)
       | "job \($j): reads a secret"),
      (.steps[] | select(.uses // "" | startswith("actions/checkout@"))
       | select(.with["persist-credentials"] | . != false and . != "false")
       | "job \($j): the checkout keeps its token")')
  [[ -z "$out" ]] || { echo "$out" >&2; return 1; }
}

# ---------------------------------------------------------------- CI-T406

# assert_key_handled NAME JOB MARKER: the script of the key step got a private
# file under the job's temporary directory and no variable with the key, and
# afterwards the key is nowhere.
assert_key_handled() {
  local name=$1 job=$2 marker=$3 path
  path=$(cat "$SIM/rec/$name.path")
  [[ "$(cat "$SIM/rec/$name.mode")" =~ ^[46]00$ ]]
  command grep -q "$marker" "$SIM/rec/$name.content"
  [[ "$path" == "$SIM/jobs/$job/temp/"* || "$path" == "$TMPDIR/"* ]] ||
    { echo "the key file is at $path" >&2; return 1; }
  run ! command grep -q "$marker" "$SIM/rec/$name.env"
  [[ ! -e "$path" ]] || { echo "the key file is still there" >&2; return 1; }
  run command grep -rl "$marker" "$SIM/jobs" "$SIM/artifacts" "$SIM/live" \
    "$SIM/steps.log" "$SIM/log" "$TMPDIR"
  [[ "$status" -eq 1 ]] || { echo "the key is left in: $output" >&2; return 1; }
}

@test "CI-T406 the bot's key reaches the signing script as a private file and is deleted" {
  sim_new
  run_update
  assert_results commit:success
  [[ "$(sim_jobs_that key-step)" == commit ]]
  diff -B "$BATS_FILE_TMPDIR/bot.sec" "$SIM/rec/bot.content"
  assert_key_handled bot commit "$SIM_BOT_MARKER"
}

@test "CI-T406 the bot's key is deleted also when signing fails" {
  sim_new
  SIM_FAIL=commit
  run_update
  assert_results commit:failure
  assert_key_handled bot commit "$SIM_BOT_MARKER"
}

@test "CI-T406 what prepare hands over is data to the job with the bot's key" {
  sim_new
  SIM_PREPARE=hostile
  run_update
  [[ ! -e "$SIM/pwned" ]] || { echo "text of prepare's version was run" >&2; sim_dump; return 1; }
  assert_results commit:failure
  assert_master_unchanged
  # nothing that another job said is pasted into the script of a step
  run wf_jq "$UPDATE" '[.jobs[].steps[].run // empty
    | scan("\\$\\{\\{[^}]*(?:needs|steps)\\.[^}]*\\}\\}")] | join(" ")'
  [[ -z "$output" ]] || { echo "pasted into run: $output" >&2; return 1; }
}

# assert_not_signed VERSION: commit refused what prepare handed over before the
# step with the key, and nothing came of the run.
assert_not_signed() {
  assert_results commit:failure test:skipped build:skipped publish:skipped \
    advance:skipped report:success
  [[ -z "$(sim_calls key-step)$(sim_calls commit-kernel-update)" ]] || {
    echo "the key step ran for the version '$1'" >&2
    sim_dump >&2
    return 1
  }
  assert_master_unchanged
}

@test "CI-T406 a version that plan did not offer is refused before the step with the key" {
  local version
  # newer, a part of the candidate, the packaged one, and two at once
  for version in 7.3.13 7.3.1 7.3.11 $'7.3.13\n7.3.12'; do
    sim_new
    SIM_VERSION=$version
    run_update
    assert_not_signed "$version"
  done
}

@test "CI-T406 a missing, malformed or unoffered version is still reported, as the first candidate" {
  local version
  for version in - '7.3.12 extra' 7.4.2; do
    sim_new
    sim_releases stable:7.4.1 stable:7.3.12
    SIM_VERSION=$version
    run_update
    assert_not_signed "$version"
    only_reports "stopped 7.4.1 commit $RUN_URL maintained"
    [[ "$(open_titles)" == "linux 7.4.1 update stopped" ]]
  done
  # with a point release only, that one is the first candidate
  sim_new
  SIM_VERSION=-
  run_update
  only_reports "stopped 7.3.12 commit $RUN_URL maintained"
}

# ---------------------------------------------------------------- CI-T407

# line_of JOB EVENT: the number of its first record.
line_of() { awk -F '\t' -v j="$1" -v e="$2" '$1 == j && $2 == e { print NR; exit }' "$SIM/log"; }

@test "CI-T407 publish authenticates the commit, signs the confirmed hash and deploys" {
  sim_new
  run_update
  assert_results publish:success
  local auth sign deploy
  auth=$(line_of publish authenticate)
  sign=$(line_of publish sign-site)
  deploy=$(line_of publish deploy)
  # an empty one would count as 0 below
  [[ -n "$auth" && -n "$sign" && -n "$deploy" ]] || { sim_dump; return 1; }
  ((auth < sign && sign < deploy))
  [[ "$(cat "$SIM/rec/confirmed")" == "sha256:$(printf 'c%.0s' {1..52})" ]]
  assert_key_handled site publish "$SIM_SITE_MARKER"
  # the key step comes after the authentication, in the workflow too
  [[ "$(wf_jq "$UPDATE" '.jobs.publish.steps
    | (map(.run // "" | test("authenticate-channel\\.sh")) | index(true)) as $auth
    | (map([.env // {} | .[] | tostring | test("SUBSTITUTE_SIGNING_KEY")] | any)
       | index(true)) as $key
    | $auth != null and $key != null and $auth < $key')" == true ]]
  [[ "$(wf_jq "$UPDATE" '.jobs.publish.permissions
    | .pages == "write" and .["id-token"] == "write"')" == true ]]
}

@test "CI-T407 advance pushes only after the live site serves this kernel's narinfo" {
  sim_new
  SIM_SITE_DELAY=4
  run_update
  assert_results advance:success
  local served push url path
  served=$(line_of advance narinfo-served)
  push=$(line_of advance advance-channel)
  [[ -n "$served" && -n "$push" ]] || { sim_dump; return 1; }
  ((served < push))
  # the narinfo of the kernel that was published, not of another one
  url=$(awk -F '\t' '$2 == "narinfo-served" { print $4; exit }' "$SIM/log")
  path=$(command grep -h '^StorePath: ' "$SIM/live"/*.narinfo)
  [[ "$path" == *linux-thinkpad-p14s-gen1-amd-7.3.12 ]]
  path=${path#StorePath: /gnu/store/}
  [[ "$url" == "$SIM_SITE/${path%%-*}.narinfo" ]]
}

@test "CI-T407 a site that never serves the kernel is given up on in time and master stays" {
  sim_new
  SIM_SITE_DELAY=100000
  # an older kernel's site still answers
  echo 'StoreDir: /gnu/store' >"$SIM/live/nix-cache-info"
  run_update
  assert_results publish:success advance:failure report:success
  [[ -z "$(sim_calls advance-channel)" ]] || { sim_dump; return 1; }
  assert_master_unchanged
  # its own limit ended the wait, not the job's timeout
  [[ -z "$(sim_calls job-timeout)" ]] || { sim_dump; return 1; }
  # and it did wait: a deployment takes a while to appear
  (($(cat "$SIM/jobs/advance/clock") >= 60))
  [[ "$(open_titles)" == "linux 7.3.12 update stopped" ]]
}

# The one narinfo of the live site, the published kernel's.
live_narinfo() { compgen -G "$SIM/live/*.narinfo"; }

# Change the served narinfo with the sed script in SPOIL.
spoil_narinfo() {
  local f before
  f=$(live_narinfo) || return 1
  before=$(<"$f")
  sed -i -e "$SPOIL" "$f"
  [[ "$(<"$f")" != "$before" ]] || { echo "nothing changed: $SPOIL" >&2; return 1; }
}

# assert_not_pushed: the site was there, but not with this kernel: no push.
assert_not_pushed() {
  assert_results publish:success advance:failure report:success
  [[ -z "$(sim_calls advance-channel)" ]] || { echo "pushed: ${SPOIL-}" >&2; sim_dump; return 1; }
  assert_master_unchanged
  [[ -z "$(sim_calls job-timeout)" ]] || { sim_dump; return 1; }
  [[ "$(open_titles)" == "linux 7.3.12 update stopped" ]]
}

@test "CI-T407 a narinfo with another hash or store path never leads to a push" {
  local other
  other=$(printf 'b%.0s' {1..52})
  # another hash, a longer one, none, and another path at the same address
  for SPOIL in "s/^NarHash: .*/NarHash: sha256:$other/" \
    's/^NarHash: .*/&0/' '/^NarHash: /d' 's/^StorePath: .*/&-debug/'; do
    sim_new
    SIM_AFTER_JOB=publish SIM_AFTER_HOOK=spoil_narinfo
    run_update
    assert_not_pushed
  done
}

# Rewrite the description in the kernel artifact, as if it had been replaced
# after publish.
FORGED_PATH=/gnu/store/$(printf 'd%.0s' {1..32})-linux-thinkpad-p14s-gen1-amd-7.3.12
FORGED_HASH=sha256:$(printf 'b%.0s' {1..52})
forge_description() {
  local f found=0
  while IFS= read -r f; do
    jq --arg p "$FORGED_PATH" --arg h "$FORGED_HASH" \
      '.store_path = $p | .nar_hash = $h' "$f" >"$f.new" && mv "$f.new" "$f" || return 1
    found=1
  done < <(find "$SIM/artifacts" -type f -name kernel.json)
  ((found)) || { echo "no description in the artifacts" >&2; return 1; }
}

@test "CI-T407 advance checks the published kernel whatever the artifact says afterwards" {
  sim_new
  SIM_AFTER_JOB=publish SIM_AFTER_HOOK=forge_description
  run_update
  assert_results advance:success
  local path
  path=$(sed -n 's/^StorePath: \/gnu\/store\///p' "$(live_narinfo)")
  [[ "$(awk -F '\t' '$2 == "narinfo-served" { print $4; exit }' "$SIM/log")" == \
    "$SIM_SITE/${path%%-*}.narinfo" ]]
}

# The site serves what the forged description says, at both addresses.
forge_site() {
  local f
  forge_description || return 1
  f=$(live_narinfo) || return 1
  sed -i -e "s/^NarHash: .*/NarHash: $FORGED_HASH/" "$f" || return 1
  printf 'StorePath: %s\nNarHash: %s\n' "$FORGED_PATH" "$FORGED_HASH" \
    >"$SIM/live/$(printf 'd%.0s' {1..32}).narinfo"
}

@test "CI-T407 a site and a description that agree with each other do not replace confirm's hash" {
  sim_new
  SIM_AFTER_JOB=publish SIM_AFTER_HOOK=forge_site
  run_update
  assert_not_pushed
}

@test "CI-T407 advance keeps a token to push with" {
  [[ "$(wf_jq "$UPDATE" '.jobs.advance
    | ([.steps[] | select(.uses // "" | startswith("actions/checkout@"))
        | .with["persist-credentials"] | . != false and . != "false"] | all)
      or ([.. | strings | test("github\\.token|secrets\\.GITHUB_TOKEN")] | any)')" == true ]]
}

# ---------------------------------------------------------------- CI-T408

@test "CI-T408 a success resolves the issues up to the version taken and reports nothing" {
  sim_new
  sim_add_issue 1 "linux 7.3.12 update stopped"
  sim_add_issue 2 "linux update check failed"
  sim_add_issue 3 "linux series 7.4 update stopped"
  run_update
  assert_results report:success
  only_reports "resolved 7.3.12"
  [[ "$(open_titles)" == "linux series 7.4 update stopped" ]]
}

@test "CI-T408 with nothing new nothing is built and the packaged version is resolved" {
  sim_new
  sim_releases stable:7.3.11
  sim_add_issue 1 "linux 7.3.11 update stopped"
  sim_add_issue 2 "linux update check failed"
  run_update
  assert_results plan:success prepare:skipped commit:skipped test:skipped \
    build:skipped confirm:skipped publish:skipped advance:skipped report:success
  only_reports "resolved 7.3.11"
  [[ -z "$(open_titles)" ]]
}

@test "CI-T408 the report names the failed job, its run and the version" {
  local job
  for job in commit test build confirm publish advance; do
    sim_new
    SIM_FAIL=$job
    run_update
    assert_results "$job:failure" report:success
    only_reports "stopped 7.3.12 $job $RUN_URL maintained"
    [[ "$(open_titles)" == "linux 7.3.12 update stopped" ]]
  done
}

@test "CI-T408 a failed preparation is reported for the version that was tried" {
  sim_new
  SIM_FAIL=prepare
  run_update
  assert_results prepare:failure commit:skipped
  only_reports "stopped 7.3.12 prepare $RUN_URL maintained"
  # the series is tried first: its issue lets the point release go first next
  sim_new
  sim_releases stable:7.4.1 stable:7.3.12
  SIM_PREPARE=fail
  run_update
  only_reports "stopped 7.4.1 prepare $RUN_URL maintained"
}

@test "CI-T408 a cancelled job is reported, and nothing is resolved" {
  sim_new
  SIM_CANCEL=publish
  sim_add_issue 1 "linux update check failed"
  run_update
  assert_results publish:cancelled report:success
  only_reports "stopped 7.3.12 publish $RUN_URL maintained"
  [[ "$(open_titles | sort)" == $'linux 7.3.12 update stopped\nlinux update check failed' ]]
}

@test "CI-T408 a failed check of kernel.org is reported without a version" {
  sim_new
  SIM_FAIL=plan
  run_update
  assert_results plan:failure report:success
  [[ "$(reports stopped)" =~ ^"stopped - plan $RUN_URL "(maintained|ended|unlisted)$ ]] ||
    { sim_dump; return 1; }
  [[ -z "$(reports resolved)" ]]
  [[ "$(open_titles)" == "linux update check failed" ]]
}

@test "CI-T408 the report of an ended series says so" {
  sim_new
  sim_releases stable:7.3.12:eol stable:7.4.1
  SIM_FAIL=build
  run_update
  only_reports "stopped 7.4.1 build $RUN_URL ended"
  [[ "$(body_of "linux 7.4.1 update stopped (packaged series ended)")" == *"end of life"* ]]
}

# The blocked series was reported once, with the lost options of blocked.txt.
assert_blocked_reported() {
  [[ "$(open_titles)" == *"linux series 7.4 update stopped"* ]] || { sim_dump; return 1; }
  [[ "$(reports 'stopped 7.4.1 ' | command grep -c .)" -eq 1 ]] || { sim_dump; return 1; }
  [[ "$(reports 'stopped 7.4.1 ')" == "stopped 7.4.1 prepare $RUN_URL maintained "?* ]] ||
    { sim_dump; return 1; }
  local body
  body=$(body_of "linux series 7.4 update stopped")
  [[ "$body" == *CONFIG_ALPHA* && "$body" == *CONFIG_BETA* ]]
}

@test "CI-T408 a blocked series is reported although the point release was taken" {
  sim_new
  sim_releases stable:7.4.1 stable:7.3.12
  SIM_PREPARE=blocked
  run_update
  assert_results prepare:success advance:success report:success
  assert_blocked_reported
  [[ "$(reports resolved)" == "resolved 7.3.12" ]]
  [[ "$(open_titles)" == "linux series 7.4 update stopped" ]]
}

@test "CI-T408 a series blocked with no point release ends the run green, with one issue" {
  sim_new
  sim_releases stable:7.4.1 stable:7.3.11
  SIM_PREPARE=only-blocked
  run_update
  assert_results plan:success prepare:success commit:skipped test:skipped \
    build:skipped confirm:skipped publish:skipped advance:skipped report:success
  assert_blocked_reported
  [[ "$(open_titles)" == "linux series 7.4 update stopped" ]]
  # the next day is the same, and says nothing new
  run_update
  assert_results prepare:success report:success
  [[ "$(open_titles)" == "linux series 7.4 update stopped" ]]
  # nothing but the packaged version may be called resolved
  run command grep -vx 'resolved 7.3.11' <<<"$(reports resolved)"
  [[ -z "$output" ]]
}

@test "CI-T408 a blocked series and a failed point release are both reported" {
  sim_new
  sim_releases stable:7.4.1 stable:7.3.12
  SIM_PREPARE=blocked-fail
  run_update
  assert_results prepare:failure report:success
  assert_blocked_reported
  [[ "$(reports 'stopped 7.3.12 ')" == "stopped 7.3.12 prepare $RUN_URL maintained" ]]
}

# Rewrite blocked.txt in every artifact, as a job that runs the new kernel could.
forge_blocked() {
  local d found=0
  for d in "$SIM/artifacts"/*/; do
    [[ -d "$d" ]] || continue
    printf '9.9.1\nlost CONFIG_FORGED gone\n' >"$d/blocked.txt"
    found=1
  done
  ((found)) || { echo "no artifact to forge" >&2; return 1; }
}

assert_nothing_forged() {
  run command grep -E '9\.9\.1|FORGED|series 9\.9' "$SIM/issues.tsv" <(reports '')
  [[ "$status" -eq 1 ]] || { echo "the report read an artifact: $output" >&2; sim_dump; return 1; }
}

@test "CI-T408 the report takes the lost options from prepare, not from an artifact" {
  # nothing was blocked, whatever an artifact says later
  sim_new
  SIM_AFTER_JOB=prepare SIM_AFTER_HOOK=forge_blocked
  run_update
  only_reports "resolved 7.3.12"
  assert_nothing_forged
  # only a blocked series
  sim_new
  sim_releases stable:7.4.1 stable:7.3.11
  SIM_PREPARE=only-blocked SIM_AFTER_JOB=prepare SIM_AFTER_HOOK=forge_blocked
  run_update
  assert_blocked_reported
  assert_nothing_forged
  # a blocked series and a failed point release
  sim_new
  sim_releases stable:7.4.1 stable:7.3.12
  SIM_PREPARE=blocked-fail SIM_AFTER_JOB=prepare SIM_AFTER_HOOK=forge_blocked
  run_update
  assert_results prepare:failure report:success
  assert_blocked_reported
  assert_nothing_forged
}

@test "CI-T408 a series that failed before gives way to the point release, and is tried again after it" {
  sim_new
  sim_releases stable:7.4.1 stable:7.3.12
  sim_add_issue 1 "linux 7.4.1 update stopped"
  run_update
  assert_results advance:success report:success
  [[ "$(sim_calls commit-kernel-update | cut -f3)" == *" 7.3.12 "* ]]
  # resolving the point release leaves the issue of the series open
  [[ "$(open_titles)" == "linux 7.4.1 update stopped" ]]
}
