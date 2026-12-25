#!/usr/bin/env bats
# ci.yml skips the test jobs on a push whose commit already passed them in a
# pull request. Each check is a function over a workflow file; every test first
# shows that the check accepts tests/fixtures/commit-already-tested/ci-good.yml
# and rejects broken variants of it, then applies it to the real ci.yml
# (WF_DIR overrides the directory).

# The jq and yq programs are single-quoted on purpose; bats runs each test in a
# subshell.
# shellcheck disable=SC2016

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  load ../fixtures/workflows/lib
  common_setup
  CI="$WF_DIR/ci.yml"
  GOOD="$REPO_ROOT/tests/fixtures/commit-already-tested/ci-good.yml"
}

teardown() {
  common_teardown
}

# jq: a value of "if:" or "${{ }}" without the braces and outer spaces.
JQ_BARE='def bare: tostring | gsub("^\\s*(\\$\\{\\{)?\\s*|\\s*(\\}\\})?\\s*$"; "");'

# violations FILE PROGRAM: run the jq PROGRAM, which emits one line per
# violation; print them and return 1 if there is any.
violations() {
  local out
  out=$(wf_jq "$1" "$JQ_BARE $2") || return 1
  [[ -z "$out" ]] || { printf '%s: %s\n' "$(basename "$1")" "$out"; return 1; }
}

# rejects CHECK YQ_EDIT...: CHECK fails on each edited copy of the good sample.
rejects() {
  local check=$1 edit bad=0 n=0
  shift
  for edit in "$@"; do
    n=$((n + 1))
    yq "$edit" "$GOOD" >"$TEST_ROOT/bad$n.yml" || return 1
    if cmp -s <(yq '.' "$GOOD") "$TEST_ROOT/bad$n.yml"; then
      echo "the edit changes nothing: $edit" >&2
      bad=1
    elif "$check" "$TEST_ROOT/bad$n.yml" >/dev/null 2>&1; then
      echo "$check accepts a sample with: $edit" >&2
      bad=1
    fi
  done
  return "$bad"
}

# accepts_good CHECK
accepts_good() {
  run "$1" "$GOOD"
  echo "$output"
  [[ "$status" -eq 0 ]]
}

# holds_for_ci CHECK
holds_for_ci() {
  wf_need "$CI"
  run "$1" "$CI"
  echo "$output"
  [[ "$status" -eq 0 ]]
}

# ---------------------------------------------------------------- CI-T290

check_always_authenticated() {
  violations "$1" '
    (.jobs.authenticate // null) as $a
    | if $a == null then "no job authenticate"
      else
        ($a | select(has("if")) | "job authenticate has an if"),
        ([$a.steps[]? | select((.run // "") | test("scripts/authenticate-channel\\.sh"))] as $s
         | if ($s | length) == 0 then "no authentication step"
           else $s[]
             | (select(has("if")) | "the authentication step has an if"),
               (select(has("continue-on-error"))
                | "the authentication step has continue-on-error")
           end)
      end'
}

@test "CI-T290 every push and pull request authenticates the channel, and a failure stops the run" {
  accepts_good check_always_authenticated
  rejects check_always_authenticated \
    '.jobs.authenticate.if = "github.event_name == '\''pull_request'\''"' \
    '.jobs.authenticate.steps[0].if = "github.event_name == '\''pull_request'\''"' \
    '.jobs.authenticate.steps[0].continue-on-error = true' \
    '.jobs.authenticate.steps[0].continue-on-error = false' \
    'del(.jobs.authenticate.steps[0])'
  holds_for_ci check_always_authenticated
}

# ---------------------------------------------------------------- CI-T291

check_lookup_step_placed() {
  violations "$1" '
    .jobs.authenticate as $a
    | [$a.steps | to_entries[] | select(.value.id == "lookup")] as $l
    | [$a.steps | to_entries[]
       | select((.value.run // "") | test("scripts/authenticate-channel\\.sh")) | .key] as $auth
    | ($a | select(.permissions != {"contents": "read", "actions": "read"})
       | "permissions are \(.permissions | tojson), want contents: read and actions: read"),
      ($a | select((.outputs.tested // "" | test("^\\$\\{\\{.*\\}\\}$") | not)
                   or (.outputs.tested | bare) != "steps.lookup.outputs.tested")
       | "output tested is \(.outputs.tested | tojson)"),
      if ($l | length) != 1 then "want one step with id lookup, found \($l | length)"
      else $l[0] as {key: $i, value: $s}
        | (select($i != ($a.steps | length) - 1) | "lookup is not the last step"),
          (select(($auth | length) == 0 or $i <= ($auth | max))
           | "lookup does not come after the authentication"),
          (select(($s.if // "" | bare) != "github.event_name == '\''push'\''")
           | "lookup if is \($s.if | tojson), want only on push"),
          (select($s["continue-on-error"] != true) | "lookup lacks continue-on-error: true"),
          (select(($s.env.GH_TOKEN // "" | test("^\\$\\{\\{.*\\}\\}$") | not)
                  or ($s.env.GH_TOKEN | bare) != "github.token")
           | "lookup GH_TOKEN is \($s.env.GH_TOKEN | tojson)")
      end'
}

@test "CI-T291 the lookup runs last in authenticate, only on push, with read access to runs and sets the output tested" {
  accepts_good check_lookup_step_placed
  rejects check_lookup_step_placed \
    'del(.jobs.authenticate.steps[1])' \
    '.jobs.authenticate.steps |= [.[1], .[0]]' \
    '.jobs.authenticate.steps += [{"run": "echo later"}]' \
    'del(.jobs.authenticate.steps[1].if)' \
    '.jobs.authenticate.steps[1].if = "github.event_name != '\''schedule'\''"' \
    '.jobs.authenticate.steps[1].if = "always()"' \
    'del(.jobs.authenticate.steps[1].continue-on-error)' \
    'del(.jobs.authenticate.steps[1].env)' \
    '.jobs.authenticate.steps[1].env.GH_TOKEN = "${{ secrets.OTHER }}"' \
    'del(.jobs.authenticate.permissions)' \
    'del(.jobs.authenticate.permissions.actions)' \
    'del(.jobs.authenticate.permissions.contents)' \
    '.jobs.authenticate.permissions.issues = "write"' \
    '.jobs.authenticate.permissions.actions = "write"' \
    'del(.jobs.authenticate.outputs)' \
    '.jobs.authenticate.outputs.tested = "true"' \
    '.jobs.authenticate.outputs.tested = "steps.lookup.outputs.tested"'
  holds_for_ci check_lookup_step_placed
}

# ---------------------------------------------------------------- CI-T292

check_only_true_skips() {
  violations "$1" '
    (("unit", "integration", "slow") as $j
     | (.jobs[$j].if // "" | bare) as $if
     | select($if != "needs.authenticate.outputs.tested != '\''true'\''")
     | "job \($j): if is \(.jobs[$j].if | tojson)"),
    (paths(type == "string") as $p
     | getpath($p) as $v
     | select($v | test("outputs\\s*(\\.\\s*tested\\b|\\[\\s*\u0027tested\u0027\\s*\\])|steps\\.lookup\\b|needs\\.\\*|toJSON\\(\\s*(needs|steps)\\b"; "i"))
     | select(($p | length) == 3 and $p[0] == "jobs" and $p[2] == "if"
              and ($p[1] | IN("unit", "integration", "slow")) | not)
     | select($p != ["jobs", "authenticate", "outputs", "tested"])
     | "\($p | map(tostring) | join(".")) reads the lookup result")'
}

@test "CI-T292 unit, integration and slow are skipped only when tested is true, and nothing else reads it" {
  accepts_good check_only_true_skips
  rejects check_only_true_skips \
    'del(.jobs.unit.if)' \
    'del(.jobs.integration.if)' \
    'del(.jobs.slow.if)' \
    '.jobs.unit.if = "needs.authenticate.outputs.tested == '\''false'\''"' \
    '.jobs.integration.if = "needs.authenticate.outputs.tested != '\''false'\''"' \
    '.jobs.slow.if = "!needs.authenticate.outputs.tested"' \
    '.jobs.slow.if = "always() && needs.authenticate.outputs.tested != '\''true'\''"' \
    '.jobs.authenticate.steps[0].env.X = "${{ steps.lookup.outputs.tested }}"' \
    '.jobs.unit.steps[0].if = "needs.authenticate.outputs.tested != '\''true'\''"' \
    '.jobs.unit.steps[0].env.X = "${{ needs.authenticate.outputs[\"tested\"] }}" | .jobs.unit.steps[0].env.X |= sub("\"", "'\''")' \
    '.jobs.extra = {"needs": "authenticate", "if": "needs.authenticate.outputs.tested == '\''true'\''", "runs-on": "x", "steps": [{"run": "true"}]}' \
    '.jobs.slow.steps[0].env.ALL = "${{ toJSON(needs) }}"'
  holds_for_ci check_only_true_skips
}

# ---------------------------------------------------------------- CI-T293

# check_lookup_step_runs FILE: run the lookup step of FILE in a sandbox with
# stand-ins for scripts/commit-already-tested.sh. It must succeed in every case
# and set tested=true only when the script printed true.
check_lookup_step_runs() {
  local f=$1 i case_name body tested rc bad=0 script
  i=$(wf_jq "$f" '[.jobs.authenticate.steps | to_entries[] | select(.value.id == "lookup") | .key] | .[0] // ""') || return 1
  [[ -n "$i" ]] || { echo "no step with id lookup in job authenticate"; return 1; }
  wf_sandbox
  script="$WF_WS/scripts/commit-already-tested.sh"
  for case_name in true false missing crashes killed silent; do
    rm -f "$script" "$WF_REC/github_output" "$WF_REC/lookup.args"
    : >"$WF_REC/github_output"
    case "$case_name" in
      true) body='echo "reason" >&2; echo true' ;;
      false) body='echo "reason" >&2; echo false' ;;
      missing) body='' ;;
      crashes) body='echo "boom" >&2; exit 1' ;;
      killed) body='kill -TERM $$' ;;
      silent) body='exit 0' ;;
    esac
    if [[ -n "$body" ]]; then
      printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" >"$WF_REC/lookup.args"\n%s\n' "$body" >"$script"
      chmod +x "$script"
    fi
    rc=0
    wf_exec_step "$f" authenticate "$i" >"$WF_REC/step.log" 2>&1 || rc=$?
    tested=$(sed -n 's/^tested=//p' "$WF_REC/github_output" | tail -n 1)
    if [[ "$rc" -ne 0 ]]; then
      echo "script $case_name: the step failed with status $rc: $(cat "$WF_REC/step.log")"
      bad=1
    fi
    if [[ "$case_name" == true ]]; then
      [[ "$tested" == true ]] || { echo "script true: tested is '$tested'"; bad=1; }
      if [[ "$(cat "$WF_REC/lookup.args" 2>/dev/null)" != $'ci.yml\n0000000000000000000000000000000000000000' ]]; then
        echo "script true: arguments are not ci.yml and \$GITHUB_SHA: $(cat "$WF_REC/lookup.args" 2>/dev/null)"
        bad=1
      fi
    elif [[ "$tested" == true ]]; then
      echo "script $case_name: tested is true"
      bad=1
    fi
  done
  return "$bad"
}

@test "CI-T293 the lookup step sets tested=true only when the script says true, and never fails" {
  accepts_good check_lookup_step_runs
  local run='.jobs.authenticate.steps[1].run = '
  rejects check_lookup_step_runs \
    "$run"'"echo tested=true >>\"$GITHUB_OUTPUT\""' \
    "$run"'"echo tested=false >>\"$GITHUB_OUTPUT\""' \
    "$run"'"result=$(scripts/commit-already-tested.sh ci.yml \"$GITHUB_SHA\")\necho \"tested=$result\" >>\"$GITHUB_OUTPUT\""' \
    "$run"'"scripts/commit-already-tested.sh ci.yml \"$GITHUB_SHA\" && t=true || t=true\necho tested=$t >>\"$GITHUB_OUTPUT\""' \
    "$run"'"echo \"tested=$(scripts/commit-already-tested.sh ci.yml master)\" >>\"$GITHUB_OUTPUT\""'
  holds_for_ci check_lookup_step_runs
}

# ---------------------------------------------------------------- CI-T294

check_no_forced_skip() {
  violations "$1" '
    (.on | objects | .workflow_dispatch | objects | select(has("inputs"))
     | "workflow_dispatch has inputs"),
    (paths(type == "string") as $p
     | getpath($p)
     | select(test("(^|[^A-Za-z0-9_.-])(vars|inputs)\\s*[.\\[]|github\\.event\\.inputs|toJSON\\(\\s*(vars|inputs)\\b"; "i"))
     | "\($p | map(tostring) | join(".")) reads an input or a configuration variable")'
}

@test "CI-T294 no workflow input or configuration variable can force a skip" {
  accepts_good check_no_forced_skip
  rejects check_no_forced_skip \
    '.on.workflow_dispatch.inputs.skip.type = "boolean"' \
    '.jobs.unit.if = "needs.authenticate.outputs.tested != '\''true'\'' && !inputs.skip"' \
    '.jobs.slow.if = "vars.SKIP_TESTS != '\''true'\''"' \
    '.jobs.authenticate.outputs.tested = "${{ vars.TESTED || steps.lookup.outputs.tested }}"' \
    '.jobs.authenticate.steps[1].env.FORCE = "${{ github.event.inputs.skip }}"'
  holds_for_ci check_no_forced_skip
}
