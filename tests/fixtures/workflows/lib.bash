# shellcheck shell=bash
# Rule checker for GitHub workflow files (design D6) and helpers to read the
# real workflows. Load after helpers/common:
#   load ../helpers/common
#   load ../fixtures/workflows/lib
# Needs yq (mikefarah), jq, actionlint and grep from manifest.scm.
#
# Every wf_rule_* function takes FILE [NAME]: it prints one line per violation,
# prefixed with NAME (default: the basename of FILE), and returns 1 when there
# is any. NAME also decides the one exception to "contents: read only": a job
# called kernel-watch in a file called kernel-watch.yml may have issues: write.
WF_FIXTURES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Directory of the real workflows; WF_DIR overrides it.
WF_DIR="${WF_DIR:-$REPO_ROOT/.github/workflows}"

WF_RULES=(permissions_top permissions_jobs actions_pinned timeouts
  no_pull_request_target secrets no_publish actionlint)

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

# Jobs grant nothing beyond contents: read, except issues: write on the
# kernel-watch job of kernel-watch.yml.
wf_rule_permissions_jobs() {
  local name=${2:-$(basename "$1")} out
  out=$(wf_jq "$1" --arg file "$name" '
    .jobs | to_entries[] | .key as $j
    | select(.value | has("permissions"))
    | .value.permissions as $p
    | if ($p | type) != "object" then
        "job \($j): permissions \($p | tojson) is not a map"
      else $p | to_entries[]
        | select(.value != "none"
                 and (.key == "contents" and .value == "read" | not)
                 and ($file == "kernel-watch.yml" and $j == "kernel-watch"
                      and .key == "issues" and .value == "write" | not))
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

# Only secrets.GITHUB_TOKEN; no secrets: inherit, no secrets[...] indexing.
wf_rule_secrets() {
  local out
  out=$({
    command grep -oE 'secrets\.[A-Za-z0-9_]+' "$1" | command grep -vx 'secrets\.GITHUB_TOKEN' || true
    command grep -E 'secrets[[:space:]]*\[' "$1" | sed 's/^[[:space:]]*/indexes secrets: /' || true
    command grep -E '^[[:space:]]*secrets:[[:space:]]*inherit' "$1" | sed 's/^[[:space:]]*/uses /' || true
  })
  _wf_report "${2:-$(basename "$1")}" "$out"
}

# No run: step publishes or merges anything.
wf_rule_no_publish() {
  local out
  out=$(wf_jq "$1" '.jobs[].steps[]?.run // empty' |
    command grep -E '(^|[^[:alnum:]_./-])(git[[:space:]]+(-C[[:space:]]+[^[:space:]]+[[:space:]]+)?(push|commit|tag|merge)|gh[[:space:]]+pr[[:space:]]+merge|gh[[:space:]]+release[[:space:]]+create)([^[:alnum:]_-]|$)' |
    sed 's/^[[:space:]]*/forbidden command in run: /' || true)
  _wf_report "${2:-$(basename "$1")}" "$out"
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
