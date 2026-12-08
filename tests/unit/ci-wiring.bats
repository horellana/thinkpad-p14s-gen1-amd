#!/usr/bin/env bats
# Workflow wiring: every repository script a workflow step runs exists and is
# executable.

setup() {
  load ../helpers/common
  cd "$REPO_ROOT"
}

# run_commands FILE: the text of every "run:" step (inline and block form).
run_commands() {
  awk '
    inrun && (/^[[:space:]]*$/ || match($0, /^[[:space:]]*/) && RLENGTH > keyind) { print; next }
    { inrun = 0 }
    match($0, /^[[:space:]]*(- )?run:/) {
      line = $0
      sub(/^[[:space:]]*(- )?run:[[:space:]]*/, "", line)
      match($0, /^[[:space:]]*(- )?/)
      keyind = RLENGTH
      inrun = 1
      print line
    }
  ' "$1"
}

@test "CI-T76 every ci/ and scripts/ script a workflow runs exists and is executable, and ci/channels.lock exists" {
  local wf scripts=() s
  [[ -f ci/channels.lock ]]
  for wf in .github/workflows/*.yml; do
    while IFS= read -r s; do scripts+=("$s"); done < <(run_commands "$wf" |
      command grep -oE '(ci|scripts)/[A-Za-z0-9_./-]+\.sh' | sort -u)
  done
  [[ ${#scripts[@]} -ge 3 ]]
  for s in "${scripts[@]}"; do
    [[ -f "$s" ]] || { echo "missing: $s" >&2; return 1; }
    [[ -x "$s" ]] || { echo "not executable: $s" >&2; return 1; }
  done
}

CI_WORKFLOW=.github/workflows/ci.yml

# step_index JOB RUN_REGEX: index of the first step of JOB whose run matches.
step_index() {
  yq -r "[.jobs.\"$1\".steps | to_entries | .[] | select((.value.run // \"\") | test(\"$2\")) | .key] | .[0] // \"\"" "$CI_WORKFLOW"
}

@test "CI-T79 jobs that run channel-auth check out the full history and create the local keyring branch before running their script" {
  local job script_re fetch run depth
  for job in authenticate integration; do
    case "$job" in
      authenticate) script_re='scripts/authenticate-channel\\.sh' ;;
      integration) script_re='scripts/verify\\.sh --from integration' ;;
    esac
    depth=$(yq -r ".jobs.\"$job\".steps[] | select((.uses // \"\") | test(\"^actions/checkout@\")) | .with.\"fetch-depth\"" "$CI_WORKFLOW")
    [[ "$depth" == "0" ]] || { echo "$job: checkout fetch-depth is '$depth', want 0" >&2; return 1; }
    fetch=$(step_index "$job" 'git fetch origin keyring:keyring')
    run=$(step_index "$job" "$script_re")
    [[ -n "$run" ]] || { echo "$job: no step runs its script" >&2; return 1; }
    [[ -n "$fetch" ]] || { echo "$job: no step runs 'git fetch origin keyring:keyring'" >&2; return 1; }
    (( fetch < run )) || { echo "$job: keyring fetch (step $fetch) is not before the script step ($run)" >&2; return 1; }
  done
}

@test "CI-T80 the integration stage step sets a per-test BATS_TEST_TIMEOUT shorter than the job timeout" {
  local idx val minutes
  idx=$(step_index integration 'scripts/verify\\.sh --from integration --to integration')
  [[ -n "$idx" ]]
  val=$(yq -r ".jobs.integration.steps[$idx].env.BATS_TEST_TIMEOUT // \"\"" "$CI_WORKFLOW")
  minutes=$(yq -r '.jobs.integration."timeout-minutes"' "$CI_WORKFLOW")
  [[ "$val" =~ ^[1-9][0-9]*$ ]] || { echo "BATS_TEST_TIMEOUT is '$val', want a positive integer literal" >&2; return 1; }
  [[ "$minutes" =~ ^[1-9][0-9]*$ ]]
  (( val < minutes * 60 )) || { echo "BATS_TEST_TIMEOUT $val >= job timeout $((minutes * 60))s" >&2; return 1; }
}
