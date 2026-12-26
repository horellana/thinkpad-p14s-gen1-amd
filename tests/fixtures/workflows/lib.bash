# shellcheck shell=bash
# The jq programs are single-quoted on purpose; WF_FIXTURES is for the tests.
# shellcheck disable=SC2016,SC2034
# Rule checker for GitHub workflow files (design D6) and helpers to read the
# real workflows. Load after helpers/common:
#   load ../helpers/common
#   load ../fixtures/workflows/lib
# Needs yq (mikefarah), jq, actionlint and grep from manifest.scm.
#
# Every wf_rule_* function takes FILE [NAME]: it prints one line per violation,
# prefixed with NAME (default: the basename of FILE), and returns 1 when there
# is any. NAME also decides the exceptions. A job called publish in a file
# called kernel-build.yml, kernel-update.yml or kernel-newest-guix.yml may have
# pages: write and id-token: write, use the environment substitutes and hold the
# substitute key.
# In kernel-update.yml, moreover, the job plan may have issues: read, report
# issues: write and advance contents: write, and the job commit uses the
# environment channel-updates and holds the bot's key (see wf_rule_secrets).
WF_FIXTURES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Directory of the real workflows; WF_DIR overrides it.
WF_DIR="${WF_DIR:-$REPO_ROOT/.github/workflows}"

WF_RULES=(permissions_top permissions_jobs actions_pinned timeouts
  no_pull_request_target workflow_run secrets environment no_publish actionlint)

# wf_json FILE: the workflow as JSON.
wf_json() { yq -o=json '.' "$1"; }

# wf_jq FILE JQ_ARGS...: run jq over the workflow as JSON (raw output).
wf_jq() {
  local f=$1
  shift
  wf_json "$f" | jq -r "$@"
}

# _wf_report NAME OUTPUT: print OUTPUT's lines prefixed with NAME; 1 if any.
_wf_report() {
  local line
  [[ -n "$2" ]] || return 0
  while IFS= read -r line; do printf '%s: %s\n' "$1" "$line"; done <<<"$2"
  return 1
}

# Top level grants nothing beyond contents: read.
wf_rule_permissions_top() {
  local out
  out=$(wf_jq "$1" '
    if has("permissions") | not then "no top-level permissions block"
    elif (.permissions | type) != "object" then
      "top-level permissions is \(.permissions | tojson), expected a map"
    else .permissions | to_entries[]
      | select(.value != "none" and (.key == "contents" and .value == "read" | not))
      | "top-level permissions grant \(.key): \(.value)"
    end') || return 1
  _wf_report "${2:-$(basename "$1")}" "$out"
}

# Jobs grant nothing beyond contents: read, except: pages: write and id-token:
# write on the publish job of kernel-build.yml, kernel-update.yml and
# kernel-newest-guix.yml; actions:
# read on the jobs that look up earlier runs (authenticate in ci.yml, confirm in
# kernel-build.yml); and in kernel-update.yml issues: read on plan, issues:
# write on report and contents: write on advance.
wf_rule_permissions_jobs() {
  local name=${2:-$(basename "$1")} out
  out=$(wf_jq "$1" --arg file "$name" '
    def excepted($j; $key; $value):
      [$file, $j, $key, $value] | IN(
        ["ci.yml", "authenticate", "actions", "read"],
        ["kernel-build.yml", "confirm", "actions", "read"],
        ["kernel-build.yml", "publish", "pages", "write"],
        ["kernel-build.yml", "publish", "id-token", "write"],
        ["kernel-update.yml", "publish", "pages", "write"],
        ["kernel-update.yml", "publish", "id-token", "write"],
        ["kernel-newest-guix.yml", "publish", "pages", "write"],
        ["kernel-newest-guix.yml", "publish", "id-token", "write"],
        ["kernel-update.yml", "plan", "issues", "read"],
        ["kernel-update.yml", "report", "issues", "write"],
        ["kernel-update.yml", "advance", "contents", "write"]);
    .jobs | to_entries[] | .key as $j
    | select(.value | has("permissions"))
    | .value.permissions as $p
    | if ($p | type) != "object" then
        "job \($j): permissions \($p | tojson) is not a map"
      else $p | to_entries[]
        | select(.value != "none"
                 and (.key == "contents" and .value == "read" | not)
                 and (excepted($j; .key; .value) | not))
        | "job \($j): permissions grant \(.key): \(.value)"
      end') || return 1
  _wf_report "$name" "$out"
}

# Every uses: (step or reusable-workflow job) is local or a 40-hex SHA.
wf_rule_actions_pinned() {
  local out
  out=$(wf_jq "$1" '
    .jobs | to_entries[] | .key as $j
    | ((.value.uses // empty), (.value.steps[]?.uses // empty))
    | select(startswith("./") | not)
    | select(test("@[0-9a-f]{40}$") | not)
    | "job \($j): action \(.) is not pinned to a 40-hex commit SHA"') || return 1
  _wf_report "${2:-$(basename "$1")}" "$out"
}

# Every job has a literal timeout-minutes between 1 and 350.
wf_rule_timeouts() {
  local out
  out=$(wf_jq "$1" '
    .jobs | to_entries[] | .key as $j
    | select(.value | has("uses") | not)
    | .value["timeout-minutes"] as $t
    | if $t == null then "job \($j): no timeout-minutes"
      elif ($t | type) != "number" then
        "job \($j): timeout-minutes \($t | tojson) is not a literal number"
      elif $t < 1 or $t > 350 then "job \($j): timeout-minutes \($t) is outside 1..350"
      else empty end') || return 1
  _wf_report "${2:-$(basename "$1")}" "$out"
}

# wf_triggers FILE: the trigger names, one per line, whatever the form of on:.
wf_triggers() {
  wf_jq "$1" '.on | if type == "object" then keys elif type == "array" then . else [.] end | .[]'
}

wf_rule_no_pull_request_target() {
  local out
  out=$(wf_triggers "$1" | command grep -x pull_request_target || true)
  [[ -z "$out" ]] || out="triggers on pull_request_target"
  _wf_report "${2:-$(basename "$1")}" "$out"
}

# workflow_run starts a workflow with the rights of master when another one
# ends. Only kernel-newest-guix.yml may use it, and only for a completed run of
# kernel-update on master.
wf_rule_workflow_run() {
  local name=${2:-$(basename "$1")} out
  wf_triggers "$1" | command grep -qx workflow_run || return 0
  out=$(wf_jq "$1" --arg file "$name" '
    (if .on | type == "object" then .on.workflow_run else null end) as $t
    | if $file != "kernel-newest-guix.yml" then "triggers on workflow_run"
      elif $t != {workflows: ["kernel-update"], types: ["completed"], branches: ["master"]}
      then "workflow_run is not exactly completed runs of kernel-update on master"
      else empty end') || return 1
  _wf_report "$name" "$out"
}

# wf_secret_refs FILE: every use of the secrets context other than
# secrets.GITHUB_TOKEN, as a JSON array of {path, expr, value}. It looks at the
# ${{ }} expressions of every string (and at a whole "if:" without them), so it
# sees secrets.X in any case, secrets['X'] and toJSON(secrets).
wf_secret_refs() {
  local program
  program=$(
    cat <<'JQ'
def is_if($p): ($p | length) > 0 and $p[-1] == "if"
  and (($p | length) == 3 or (($p | length) == 5 and $p[2] == "steps"));
def expressions($p):
  if is_if($p) and (contains("${{") | not) then .
  else scan("\\$\\{\\{(?:'[^']*'|[^'}]|\\}(?!\\}))*\\}\\}") end;
def uses_secrets:
  gsub("'[^']*'"; "''")
  | gsub("(?<![A-Za-z0-9_.-])secrets\\.GITHUB_TOKEN(?![A-Za-z0-9_-])"; "")
  | test("(^|[^A-Za-z0-9_.-])secrets($|[^A-Za-z0-9_-])"; "i");
[ paths(type == "string") as $p
  | getpath($p) as $v
  | $v | expressions($p)
  | select(uses_secrets)
  | {path: $p, expr: ., value: $v} ]
JQ
  )
  wf_json "$1" | jq -c "$program"
}

# The only jobs that may hold a secret: the file and job, the secret and the
# environment that keeps it.
WF_KEY_JOBS='[
  {"file": "kernel-build.yml", "job": "publish",
   "secret": "SUBSTITUTE_SIGNING_KEY", "environment": "substitutes"},
  {"file": "kernel-update.yml", "job": "publish",
   "secret": "SUBSTITUTE_SIGNING_KEY", "environment": "substitutes"},
  {"file": "kernel-newest-guix.yml", "job": "publish",
   "secret": "SUBSTITUTE_SIGNING_KEY", "environment": "substitutes"},
  {"file": "kernel-update.yml", "job": "commit",
   "secret": "KERNEL_UPDATE_SIGNING_KEY", "environment": "channel-updates"}]'

# Only secrets.GITHUB_TOKEN, and no secrets: inherit. The exceptions are those
# of WF_KEY_JOBS: one step of that job may hold exactly
# ${{ secrets.<its secret> }} in its env:.
wf_rule_secrets() {
  local name=${2:-$(basename "$1")} refs out
  refs=$(wf_secret_refs "$1") || return 1
  out=$(wf_jq "$1" --arg file "$name" --argjson refs "$refs" \
    --argjson keys "$WF_KEY_JOBS" '
    def allowed:
      . as $ref
      | ($ref.path | length) == 6
      and $ref.path[0] == "jobs" and $ref.path[2] == "steps"
      and $ref.path[4] == "env"
      and any($keys[];
        .file == $file and .job == $ref.path[1]
        and (.secret as $s | $ref.value
             | test("^\\$\\{\\{\\s*secrets\\.\($s)\\s*\\}\\}$")));
    ($refs[] | select(allowed | not)
      | "\(.path | map(tostring) | join(".")): uses \(.expr)"),
    ([$refs[] | select(allowed) | {job: .path[1], step: .path[3]}]
      | group_by(.job)[]
      | select([.[].step] | unique | length > 1)
      | "more than one step of job \(.[0].job) holds the signing key"),
    (.jobs | to_entries[] | select(.value.secrets == "inherit")
      | "job \(.key): secrets: inherit")') || return 1
  _wf_report "$name" "$out"
}

# No job has an environment, except those of WF_KEY_JOBS, which may use theirs
# and must use it when they name their key.
wf_rule_environment() {
  local name=${2:-$(basename "$1")} refs out
  refs=$(wf_secret_refs "$1") || return 1
  out=$(wf_jq "$1" --arg file "$name" --argjson refs "$refs" \
    --argjson keys "$WF_KEY_JOBS" '
    .jobs | to_entries[] | .key as $j
    | first(($keys[] | select(.file == $file and .job == $j)), null) as $key
    | if .value | has("environment") then
        .value.environment as $e
        | (if ($e | type) == "object" then $e.name else $e end) as $n
        | select($key == null or $n != $key.environment)
        | "job \($j): environment \($e | tojson) is not allowed"
      else
        select($key != null and any($refs[];
          .path[0] == "jobs" and .path[1] == $j
          and (.expr | ascii_upcase | contains($key.secret))))
        | "job \($j): uses the signing key without environment \($key.environment)"
      end') || return 1
  _wf_report "$name" "$out"
}

# No run: step publishes or merges anything. The two scripts that sign a commit
# and push it are run by their own job of kernel-update.yml only.
wf_rule_no_publish() {
  local name=${2:-$(basename "$1")} out scripts
  out=$(wf_jq "$1" '.jobs[].steps[]?.run // empty' |
    command grep -E '(^|[^[:alnum:]_./-])(git[[:space:]]+(-C[[:space:]]+[^[:space:]]+[[:space:]]+)?(push|commit|tag|merge)|gh[[:space:]]+pr[[:space:]]+merge|gh[[:space:]]+release[[:space:]]+create)([^[:alnum:]_-]|$)' |
    sed 's/^[[:space:]]*/forbidden command in run: /' || true)
  scripts=$(wf_jq "$1" --arg file "$name" '
    .jobs | to_entries[] | .key as $j
    | .value.steps[]?.run // empty
    | . as $run
    | (["commit-kernel-update", "commit"], ["advance-channel", "advance"])
      as [$script, $owner]
    | select($run | contains($script))
    | select($file == "kernel-update.yml" and $j == $owner | not)
    | "job \($j): runs \($script).sh"') || return 1
  _wf_report "$name" "$out${out:+${scripts:+$'\n'}}$scripts"
}

wf_rule_actionlint() {
  local out
  out=$(actionlint "$1" 2>&1) || true
  _wf_report "${2:-$(basename "$1")}" "$out"
}

# wf_failing_rules FILE [NAME]: names of the rules the workflow breaks.
wf_failing_rules() {
  local r failing=()
  for r in "${WF_RULES[@]}"; do
    "wf_rule_$r" "$1" "${2:-}" >/dev/null 2>&1 || failing+=("$r")
  done
  echo "${failing[*]}"
}

# wf_check_all FILE [NAME]: every rule, all violations printed; 1 if any.
wf_check_all() {
  local r rc=0
  for r in "${WF_RULES[@]}"; do
    "wf_rule_$r" "$1" "${2:-}" || rc=1
  done
  return $rc
}

# wf_need FILE: fail with a message when a real workflow is missing.
wf_need() {
  [[ -f "$1" ]] || {
    echo "missing workflow: $1" >&2
    return 1
  }
}

# wf_real DIR: every workflow file in DIR (.yml and .yaml), one per line.
wf_real() {
  find "$1" -maxdepth 1 -type f \( -name '*.yml' -o -name '*.yaml' \) | sort
}

# wf_check_dir DIR: the four known workflows exist, and every workflow in DIR,
# known or not, passes every rule.
wf_check_dir() {
  local f rc=0
  for f in ci.yml kernel-update.yml build-spike.yml kernel-build.yml; do
    wf_need "$1/$f" || rc=1
  done
  while IFS= read -r f; do
    wf_check_all "$f" >&2 || rc=1
  done < <(wf_real "$1")
  return $rc
}

# _wf_glob_ere GLOB: a GitHub path filter pattern as an anchored ERE.
_wf_glob_ere() {
  local g=$1 re='^' c i=0
  while ((i < ${#g})); do
    c=${g:i:1}
    case "$c" in
      '*')
        if [[ "${g:i:3}" == '**/' ]]; then
          re+='(.*/)?'
          i=$((i + 2))
        elif [[ "${g:i:2}" == '**' ]]; then
          re+='.*'
          i=$((i + 1))
        else
          re+='[^/]*'
        fi
        ;;
      '.' | '(' | ')' | '{' | '}' | '|' | '^' | '$') re+="\\$c" ;;
      *) re+=$c ;; # literals, and ? + [...], which mean the same in an ERE
    esac
    i=$((i + 1))
  done
  printf '%s$\n' "$re"
}

# wf_path_runs FILE EVENT PATH: would a change of PATH alone pass EVENT's
# paths / paths-ignore filter? In paths, the last matching pattern wins and
# "!" excludes.
wf_path_runs() {
  local filter key pattern re selected
  filter=$(wf_jq "$1" --arg e "$2" '.on[$e] // {}
    | if has("paths") then "paths", .paths[]
      elif has("paths-ignore") then "paths-ignore", .["paths-ignore"][]
      else "none" end') || return 2
  key=$(head -n 1 <<<"$filter")
  [[ "$key" != none ]] || return 0
  selected=1
  [[ "$key" != paths-ignore ]] || selected=0
  while IFS= read -r pattern; do
    if [[ "$key" == paths && "$pattern" == '!'* ]]; then
      re=$(_wf_glob_ere "${pattern:1}")
      [[ ! "$3" =~ $re ]] || selected=1
    else
      re=$(_wf_glob_ere "$pattern")
      if [[ "$3" =~ $re ]]; then
        if [[ "$key" == paths ]]; then selected=0; else selected=1; fi
      fi
    fi
  done < <(tail -n +2 <<<"$filter")
  return "$selected"
}

# ---------------------------------------------- running a workflow step locally
# Steps run against stand-ins for scripts/export-kernel.sh and
# scripts/make-substitute-site.sh, in a fake checkout and a fake runner temp
# under TEST_ROOT, so that tests see what the step does, not how it is written.

# The value given to secrets.SUBSTITUTE_SIGNING_KEY: several lines, with spaces
# and quotes, like a real key.
WF_KEY_MARKER=$'(private-key\n  (ecc (d #MARKER-5f3a91# "a  b")))'

# wf_sandbox: create the fake checkout (WF_WS), runner temp (WF_RT) and record
# directory (WF_REC).
wf_sandbox() {
  WF_WS="$TEST_ROOT/workspace"
  WF_RT="$TEST_ROOT/runner-temp"
  WF_REC="$TEST_ROOT/record"
  mkdir -p "$WF_WS/scripts" "$WF_RT" "$WF_REC"
  cat >"$WF_WS/scripts/export-kernel.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$WF_REC/export.args"
mkdir -p "$1"
: >"$1/kernel.nar.zst"
: >"$1/kernel.json"
STUB
  cat >"$WF_WS/scripts/make-substitute-site.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$WF_REC/site.args"
if [[ -f "$2" ]]; then
  stat -c %a "$2" >"$WF_REC/key.mode"
  cat "$2" >"$WF_REC/key.content"
fi
if [[ -e "$3" && -n "$(ls -A "$3")" ]]; then : >"$WF_REC/out-not-empty"; fi
mkdir -p "$3"
: >"$3/nix-cache-info"
exit "${WF_STUB_RC:-0}"
STUB
  chmod +x "$WF_WS"/scripts/*.sh
}

# The ${{ }} values a step sees here; anything else becomes "expr".
_wf_jq_expand() {
  cat <<'JQ'
def expand($env):
  gsub("\\$\\{\\{\\s*(?<e>.*?)\\s*\\}\\}";
    .e as $e
    | if $e == "runner.temp" then $rt
      elif $e == "github.workspace" then $ws
      elif $e == "secrets.SUBSTITUTE_SIGNING_KEY" then $key
      elif ($e | startswith("env.")) then $env[$e[4:]] // ""
      else "expr" end);
def step_env($j; $i):
  reduce ((.env // {}), (.jobs[$j].env // {}), (.jobs[$j].steps[$i].env // {})) as $m
    ({}; . as $seen | . + ($m | with_entries(.value |= (tostring | expand($seen)))));
JQ
}

# _wf_expand_jq FILE JOB INDEX PROGRAM [JQ_ARGS...]
_wf_expand_jq() {
  local f=$1 j=$2 i=$3 program=$4
  shift 4
  wf_json "$f" | jq --arg j "$j" --argjson i "$i" --arg rt "$WF_RT" \
    --arg ws "$WF_WS" --arg key "$WF_KEY_MARKER" "$@" "$(_wf_jq_expand) $program"
}

# wf_step_path FILE JOB INDEX STRING: STRING (a with: value) as that step's
# action would get it, as an absolute normalized path.
wf_step_path() {
  local value
  value=$(_wf_expand_jq "$1" "$2" "$3" 'step_env($j; $i) as $env | $s | expand($env)' \
    -r --arg s "$4") || return 1
  (cd "$WF_WS" && realpath -m -- "$value")
}

# wf_exec_step FILE JOB INDEX: run that step's run: script the way the runner
# would (bash -e, or with pipefail for "shell: bash"), in the sandbox.
wf_exec_step() {
  local script="$WF_REC/step.sh" shell pair
  local -a envs=() flags=(-e)
  _wf_expand_jq "$1" "$2" "$3" \
    'step_env($j; $i) as $env | .jobs[$j].steps[$i].run | expand($env)' -r >"$script" || return 1
  shell=$(wf_jq "$1" --arg j "$2" --argjson i "$3" '.jobs[$j].steps[$i].shell // ""')
  [[ "$shell" != bash ]] || flags=(-eo pipefail)
  while IFS= read -r -d '' pair; do envs+=("$pair"); done < <(
    _wf_expand_jq "$1" "$2" "$3" \
      'step_env($j; $i) | to_entries[] | "\(.key)=\(.value)\u0000"' -j
  )
  (
    cd "$WF_WS" &&
      env RUNNER_TEMP="$WF_RT" GITHUB_WORKSPACE="$WF_WS" WF_REC="$WF_REC" \
        GITHUB_ENV="$WF_REC/github_env" GITHUB_OUTPUT="$WF_REC/github_output" \
        GITHUB_REPOSITORY=owner/repo GITHUB_REPOSITORY_OWNER=owner \
        GITHUB_REF=refs/heads/master \
        GITHUB_SHA=0000000000000000000000000000000000000000 \
        "${envs[@]}" bash "${flags[@]}" "$script"
  )
}
