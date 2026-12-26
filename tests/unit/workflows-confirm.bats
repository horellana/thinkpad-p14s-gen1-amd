#!/usr/bin/env bats
# The confirm job of kernel-build.yml and what publish takes from it. Every
# check is first run on tests/fixtures/confirm-kernel/workflow.yml, which it
# must accept, and on changed copies, which it must reject, then on the real
# workflows (WF_DIR overrides their directory).

# The jq and yq programs are single-quoted on purpose.
# shellcheck disable=SC2016,SC2030,SC2031,SC2154

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  load ../fixtures/workflows/lib
  common_setup
  SAMPLE="$REPO_ROOT/tests/fixtures/confirm-kernel/workflow.yml"
  KBUILD="$WF_DIR/kernel-build.yml"
  SITE_URL=https://horellana.github.io/thinkpad-p14s-gen1-amd
  MASTER_ONLY="github.ref == 'refs/heads/master'"
}

teardown() {
  common_teardown
}

# mutate YQ_EXPRESSION: the sample changed by it; prints the path.
mutate() {
  local out="$TEST_ROOT/mutant.yml"
  yq "$1" "$SAMPLE" >"$out" || return 1
  if cmp -s <(yq '.' "$SAMPLE") "$out"; then
    echo "the mutation changes nothing: $1" >&2
    return 1
  fi
  echo "$out"
}

# assert_check CHECK CHANGE...: CHECK accepts the sample, rejects each changed
# copy, and accepts kernel-build.yml.
assert_check() {
  local check=$1 change file
  shift
  "$check" "$SAMPLE" || { echo "$check rejects the sample" >&2; return 1; }
  for change in "$@"; do
    file=$(mutate "$change") || return 1
    if "$check" "$file" >/dev/null 2>&1; then
      echo "$check accepts the sample changed by: $change" >&2
      return 1
    fi
  done
  wf_need "$KBUILD" && "$check" "$KBUILD"
}

# holds FILE WHAT JQ_FILTER: the filter is true of the workflow.
holds() {
  [[ "$(wf_jq "$1" --arg only "$MASTER_ONLY" "$3" 2>/dev/null)" == true ]] || {
    echo "$(basename "$1"): $2" >&2
    return 1
  }
}

check_confirm_job() {
  local f=$1 refs
  holds "$f" "no job confirm" '.jobs.confirm | type == "object"' &&
    holds "$f" "confirm: not the exact if for master" '.jobs.confirm.if == $only' &&
    holds "$f" "confirm: needs is not build" \
      '.jobs.confirm.needs | . == "build" or . == ["build"]' &&
    holds "$f" "confirm: permissions are not exactly contents and actions read" \
      '.jobs.confirm.permissions == {contents: "read", actions: "read"}' &&
    holds "$f" "confirm: timeout is not 90" '.jobs.confirm["timeout-minutes"] == 90' &&
    holds "$f" "confirm: has an environment, secrets or continue-on-error" \
      '.jobs.confirm | (has("environment") or has("secrets") or has("continue-on-error")
        or any(.steps[]; has("continue-on-error"))) | not' &&
    holds "$f" "confirm: uses always()" \
      '[.jobs.confirm | .. | strings | select(test("always\\s*\\("))] | length == 0' ||
    return 1
  refs=$(wf_secret_refs "$f") || return 1
  [[ "$(jq '[.[] | select(.path[0] != "jobs" or .path[1] == "confirm")] | length' <<<"$refs")" == 0 ]] || {
    echo "$(basename "$f"): confirm can read a secret" >&2
    return 1
  }
}

# index_of FILE JQ_SELECT: the index of the only step of confirm that matches.
index_of() {
  local found
  found=$(wf_jq "$1" ".jobs.confirm.steps // [] | to_entries[] | select(.value | $2) | .key") || return 1
  [[ "$found" =~ ^[0-9]+$ ]] || {
    echo "$(basename "$1"): confirm needs exactly one step matching: $2" >&2
    return 1
  }
  echo "$found"
}

CHECKOUT='(.uses // "") | startswith("actions/checkout@")'
SETUP='(.run // "") | test("^\\s*ci/setup-guix\\.sh\\s*$")'
DOWNLOAD='((.uses // "") | startswith("actions/download-artifact@")) and .with.name == "kernel"'
SCRIPT='(.run // "") | test("scripts/confirm-kernel\\.sh")'

check_confirm_steps() {
  local f=$1 checkout setup download script
  checkout=$(index_of "$f" "$CHECKOUT") && setup=$(index_of "$f" "$SETUP") &&
    download=$(index_of "$f" "$DOWNLOAD") && script=$(index_of "$f" "$SCRIPT") || return 1
  ((checkout < setup && setup < download && download < script)) || {
    echo "$(basename "$f"): confirm: steps out of order" >&2
    return 1
  }
  holds "$f" "confirm: checkout is not of github.sha" \
    "[.jobs.confirm.steps[] | select($CHECKOUT)
      | .with.ref // \"\${{ github.sha }}\"
      | test(\"^\\\\$\\\\{\\\\{\\\\s*github\\\\.sha\\\\s*\\\\}\\\\}$\")] | all" &&
    holds "$f" "confirm: the kernel is not this run's" \
      "[.jobs.confirm.steps[] | select($DOWNLOAD)
        | .with | has(\"run-id\") or has(\"repository\")] | any | not" &&
    holds "$f" "confirm: the script's step is not called confirm" \
      "[.jobs.confirm.steps[] | select($SCRIPT) | .id] == [\"confirm\"]" &&
    holds "$f" "confirm: uses a cache, reuse-kernel.sh or verify.sh" \
      '[.jobs.confirm.steps[] | (.uses // "" | select(test("^actions/cache"))),
         (.run // "" | select(test("reuse-kernel|verify\\.sh")))] | length == 0'
}

check_publish_needs() {
  holds "$1" "publish does not need exactly build and confirm" \
    '.jobs.publish.needs | type == "array" and sort == ["build", "confirm"]' &&
    holds "$1" "publish: its if changed" '.jobs.publish.if == $only'
}

check_hash_path() {
  holds "$1" "confirm: output nar_hash is not the confirm step's" \
    '.jobs.confirm.outputs.nar_hash // ""
     | test("^\\$\\{\\{\\s*steps\\.confirm\\.outputs\\.nar_hash\\s*\\}\\}$")' &&
    holds "$1" "confirm: the step confirm does not run the script" \
      "[.jobs.confirm.steps[] | select(.id == \"confirm\") | $SCRIPT] == [true]" &&
    holds "$1" "publish: the key step does not get the confirmed hash" \
      '[.jobs.publish.steps[]
        | select([.env // {} | .[] | tostring
                  | select(test("secrets\\.SUBSTITUTE_SIGNING_KEY"))] | length > 0)
        | .env.SUBSTITUTE_CONFIRMED_HASH // ""
        | test("^\\$\\{\\{\\s*needs\\.confirm\\.outputs\\.nar_hash\\s*\\}\\}$")] == [true]'
}

# only_one_mention DIR: only the workflows that publish name the variable,
# each on one line, comments aside.
only_one_mention() {
  local f count total=0
  while IFS= read -r f; do
    count=$(command grep -v '^[[:space:]]*#' "$f" |
      command grep -c SUBSTITUTE_CONFIRMED_HASH || true)
    ((count > 0)) || continue
    case ${f##*/} in
      kernel-build.yml | kernel-update.yml | kernel-newest-guix.yml) ;;
      *) echo "$f: names SUBSTITUTE_CONFIRMED_HASH" >&2; return 1 ;;
    esac
    [[ "$count" -eq 1 ]] || {
      echo "$f: $count lines name SUBSTITUTE_CONFIRMED_HASH, want 1" >&2
      return 1
    }
    total=$((total + 1))
  done < <(wf_real "$1")
  ((total > 0)) || { echo "$1: nothing names SUBSTITUTE_CONFIRMED_HASH" >&2; return 1; }
}

# run_confirm_step FILE SCRIPT_STATUS: run the step "confirm" in the sandbox,
# with a stand-in for the script and the artifact where it is downloaded. Sets
# ARTIFACT_DIR, and status and output (run).
run_confirm_step() {
  local f=$1 download script path
  rm -rf "$TEST_ROOT/workspace" "$TEST_ROOT/runner-temp" "$TEST_ROOT/record"
  wf_sandbox
  cat >"$WF_WS/scripts/confirm-kernel.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$WF_REC/confirm.args"
printf '%s' "${GH_TOKEN:-}" >"$WF_REC/confirm.token"
[[ "$WF_STUB_RC" -ne 0 ]] || printf 'nar_hash=sha256:stub\nsource=build\n'
exit "$WF_STUB_RC"
STUB
  chmod +x "$WF_WS/scripts/confirm-kernel.sh"
  echo kept=1 >"$WF_REC/github_output"
  download=$(index_of "$f" "$DOWNLOAD") && script=$(index_of "$f" "$SCRIPT") || return 1
  path=$(wf_jq "$f" --argjson i "$download" '.jobs.confirm.steps[$i].with.path // "."')
  ARTIFACT_DIR=$(wf_step_path "$f" confirm "$download" "$path") || return 1
  mkdir -p "$ARTIFACT_DIR"
  : >"$ARTIFACT_DIR/kernel.json"
  WF_STUB_RC=$2 run wf_exec_step "$f" confirm "$script"
}

check_confirm_run() {
  local f=$1 rc
  local -a args
  run_confirm_step "$f" 0 || return 1
  [[ "$status" -eq 0 ]] || { echo "the step failed: $output" >&2; return 1; }
  [[ "$(cat "$WF_REC/github_output")" == $'kept=1\nnar_hash=sha256:stub\nsource=build' ]] || {
    echo "GITHUB_OUTPUT does not end with the script's lines" >&2
    return 1
  }
  mapfile -t args <"$WF_REC/confirm.args"
  [[ "${#args[@]}" -eq 3 &&
    "$(cd "$WF_WS" && realpath -m -- "${args[0]}")" == "$ARTIFACT_DIR/kernel.json" &&
    "${args[1]}" == 0000000000000000000000000000000000000000 &&
    "${args[2]%/}" == "$SITE_URL" ]] || {
    echo "wrong arguments: ${args[*]}" >&2
    return 1
  }
  [[ -s "$WF_REC/confirm.token" ]] || { echo "no GH_TOKEN" >&2; return 1; }
  holds "$f" "confirm: GH_TOKEN is not github.token" \
    '[.jobs.confirm.steps[] | select(.id == "confirm") | .env.GH_TOKEN // ""
      | test("^\\$\\{\\{\\s*github\\.token\\s*\\}\\}$")] == [true]' || return 1
  for rc in 1 3; do
    run_confirm_step "$f" "$rc" || return 1
    [[ "$status" -ne 0 ]] || { echo "the step succeeds when the script exits $rc" >&2; return 1; }
  done
}

# no_override DIR: no workflow takes an input or speaks of overriding.
no_override() {
  local f
  while IFS= read -r f; do
    [[ "$(wf_jq "$f" '[.on | objects | .workflow_dispatch, .workflow_call
                        | objects | .inputs // {} | keys[]] | length')" == 0 ]] || {
      echo "$f: the workflow takes an input" >&2
      return 1
    }
  done < <(wf_real "$1")
  if command grep -rniE \
    'override|unconfirmed|(skip|force)[-_ ]?(confirm|publish)|no[-_]confirm|inputs\.' "$1" >&2; then
    return 1
  fi
}

runs_for_the_script() {
  local event
  for event in pull_request push; do
    wf_path_runs "$1" "$event" scripts/confirm-kernel.sh || {
      echo "$event: a change to scripts/confirm-kernel.sh does not start it" >&2
      return 1
    }
  done
}

@test "CI-T261 confirm runs on master after build, only reads, holds no secret and has 90 minutes" {
  assert_check check_confirm_job \
    'del(.jobs.confirm.if)' \
    '.jobs.confirm.if = "always() && github.ref == '\''refs/heads/master'\''"' \
    'del(.jobs.confirm.needs)' \
    '.jobs.confirm.permissions.actions = "write"' \
    '.jobs.confirm.permissions.pages = "write"' \
    'del(.jobs.confirm.permissions)' \
    '.jobs.confirm["timeout-minutes"] = 30' \
    '.jobs.confirm.environment = "substitutes"' \
    '.jobs.confirm.continue-on-error = true' \
    '.jobs.confirm.steps[3].continue-on-error = true' \
    '.jobs.confirm.steps[3].if = "always()"' \
    '.jobs.confirm.steps[3].env.K = "${{ secrets.SUBSTITUTE_SIGNING_KEY }}"' \
    '.env.K = "${{ secrets.SUBSTITUTE_SIGNING_KEY }}"'
}

@test "CI-T262 confirm checks out the pushed commit, installs Guix, takes the kernel and runs the script, apart from the build" {
  assert_check check_confirm_steps \
    '.jobs.confirm.steps[0].with.ref = "master"' \
    '.jobs.confirm.steps[0].with.ref = "${{ github.event.pull_request.head.sha || github.sha }}"' \
    'del(.jobs.confirm.steps[1])' \
    'del(.jobs.confirm.steps[2])' \
    '.jobs.confirm.steps[2].with.name = "other"' \
    '.jobs.confirm.steps[2].with.run-id = "1"' \
    '.jobs.confirm.steps |= reverse' \
    '.jobs.confirm.steps[3].id = "other"' \
    '.jobs.confirm.steps += [{"uses": "actions/cache/restore@0000000000000000000000000000000000000000"}]' \
    '.jobs.confirm.steps += [{"run": "scripts/reuse-kernel.sh"}]' \
    '.jobs.confirm.steps += [{"run": "scripts/verify.sh --from build"}]'
}

@test "CI-T263 publish needs both build and confirm, on master only as before" {
  assert_check check_publish_needs \
    '.jobs.publish.needs = "build"' \
    '.jobs.publish.needs = ["confirm"]' \
    '.jobs.publish.if = "always() && github.ref == '\''refs/heads/master'\''"' \
    '.jobs.publish.if = "!failure()"' \
    'del(.jobs.publish.if)'
}

@test "CI-T264 the key step gets the confirmed hash from the confirm step and from nowhere else" {
  local d="$TEST_ROOT/dir"
  mkdir -p "$d"
  cp "$SAMPLE" "$d/kernel-build.yml"
  only_one_mention "$d"
  yq '.jobs.build.env.SUBSTITUTE_CONFIRMED_HASH = "x"' "$SAMPLE" >"$d/other.yml"
  run ! only_one_mention "$d"
  echo 'run: echo "SUBSTITUTE_CONFIRMED_HASH=x" >>"$GITHUB_ENV"' >"$d/other.yml"
  run ! only_one_mention "$d"
  rm "$d/other.yml"
  echo 'run: echo "SUBSTITUTE_CONFIRMED_HASH=x" >>"$GITHUB_ENV"' >>"$d/kernel-build.yml"
  run ! only_one_mention "$d"

  assert_check check_hash_path \
    '.jobs.publish.steps[0].env.SUBSTITUTE_CONFIRMED_HASH = "${{ needs.build.outputs.nar_hash }}"' \
    'del(.jobs.publish.steps[0].env.SUBSTITUTE_CONFIRMED_HASH)' \
    '.jobs.confirm.outputs.nar_hash = "${{ steps.other.outputs.nar_hash }}"' \
    'del(.jobs.confirm.outputs)' \
    '.jobs.confirm.steps[3].run = "echo nar_hash=x"'
  only_one_mention "$WF_DIR"
}

@test "CI-T265 the confirm step appends the script's lines to GITHUB_OUTPUT and fails when the script does" {
  assert_check check_confirm_run \
    '.jobs.confirm.steps[3].run += " || true"' \
    '.jobs.confirm.steps[3].run |= sub(">>"; ">")' \
    '.jobs.confirm.steps[3].run |= sub(">>"; "| tee -a ")' \
    '.jobs.confirm.steps[3].run |= sub("GITHUB_SHA"; "RUNNER_TEMP")' \
    'del(.jobs.confirm.steps[3].env)'
}

@test "CI-T266 no workflow takes an input or mentions a way to publish unconfirmed" {
  local d="$TEST_ROOT/dir" change
  mkdir -p "$d"
  cp "$SAMPLE" "$d/kernel-build.yml"
  no_override "$d"
  for change in \
    '.on.workflow_dispatch.inputs.publish_anyway.type = "boolean"' \
    '.jobs.confirm.if = "inputs.anyway"' \
    '.jobs.publish.steps[0].env.ALLOW_UNCONFIRMED = "1"' \
    '.jobs.confirm.steps[3].name = "Override the confirmation"' \
    '.jobs.confirm.steps[3].env.SKIP_CONFIRM = "1"'; do
    echo "$change"
    yq "$change" "$SAMPLE" >"$d/kernel-build.yml"
    run ! no_override "$d"
  done
  wf_need "$KBUILD"
  no_override "$WF_DIR"
}

@test "CI-T267 a change to scripts/confirm-kernel.sh starts kernel-build.yml for pull requests and pushes" {
  assert_check runs_for_the_script \
    'del(.on.push.paths[0])' \
    'del(.on.pull_request.paths[0])'
}
