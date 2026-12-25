# shellcheck shell=bash
# The jq programs are single-quoted on purpose.
# shellcheck disable=SC2016,SC2034
# Checks and helpers for tests/unit/workflows-reuse.bats. Load after
# tests/helpers/common and tests/fixtures/workflows/lib.bash.

RK_WF_FIXTURES="$REPO_ROOT/tests/fixtures/reuse-kernel/workflows"
RK_SITE=horellana.github.io/thinkpad-p14s-gen1-amd
RK_PR="github.event_name == 'pull_request' && "

# rk_cache_violations FILE [NAME]: cache steps are only the restore and save
# actions, only in job build of kernel-build.yml, and only for pull requests.
rk_cache_violations() {
  local name=${2:-$(basename "$1")} out
  out=$(wf_jq "$1" --arg file "$name" --arg pr "$RK_PR" '
    .jobs | to_entries[] | .key as $j
    | ((.value.uses // empty | select(ascii_downcase | startswith("actions/cache"))
        | "job \($j): calls \(.)"),
       (.value.steps[]?
        | select((.uses // "") | ascii_downcase | test("^actions/cache(/|@)"))
        | (.if // "" | tostring) as $if
        | (select($file == "kernel-build.yml" and $j == "build" | not)
           | "job \($j): cache step outside job build of kernel-build.yml"),
          (select(.uses | test("^actions/cache/(restore|save)@") | not)
           | "job \($j): \(.uses) is neither restore nor save"),
          (select($if | startswith($pr) | not)
           | "job \($j): cache step not limited to pull requests: if=\($if)"),
          (select($if | contains("||"))
           | "job \($j): cache step condition has ||: \($if)")))') || return 2
  _wf_report "$name" "$out"
}

# rk_trust_violations WORKFLOW_DIR SETUP_SCRIPT: only job build of
# kernel-build.yml calls reuse-kernel.sh, the setup script does not authorize
# the site's key, and no other workflow names that key or the site.
rk_trust_violations() {
  local f name out rc=0
  while IFS= read -r f; do
    name=$(basename "$f")
    out=$(wf_jq "$f" --arg file "$name" '
      .jobs | to_entries[] | .key as $j
      | select($file == "kernel-build.yml" and $j == "build" | not)
      | select([.value | .. | strings | test("reuse-kernel\\.sh")] | any)
      | "job \($j): calls reuse-kernel.sh"') || return 2
    _wf_report "$name" "$out" || rc=1
    [[ "$name" != kernel-build.yml ]] || continue
    if command grep -qF -e substitutes.pub -e "$RK_SITE" "$f"; then
      echo "$name: names the site or its key"
      rc=1
    fi
  done < <(wf_real "$1")
  if command grep -qF -e substitutes.pub -e "$RK_SITE" "$2"; then
    echo "$(basename "$2"): names the site or its key"
    rc=1
  fi
  return $rc
}

# rk_step FILE JQ_FILTER: the index of the only step of job build that the
# filter selects; fails with a message otherwise.
rk_step() {
  local found
  found=$(wf_jq "$1" \
    ".jobs.build.steps | to_entries[] | select(.value | $2) | .key") || return 1
  [[ "$found" =~ ^[0-9]+$ ]] || {
    echo "expected exactly one step of job build matching: $2 (got: '$found')" >&2
    return 1
  }
  echo "$found"
}

# The filters that find each step of the table.
RK_CHECKOUT='(.uses // "") | startswith("actions/checkout@")'
RK_SETUP='(.run // "") | test("ci/setup-guix\\.sh")'
RK_PUBLISHED='.id == "published"'
RK_CACHE='.id == "cache"'
RK_STORED='.id == "stored"'
RK_VERIFY='(.run // "") | test("scripts/verify\\.sh")'
RK_EXPORT='(.run // "") | test("scripts/export-kernel\\.sh")'
RK_REPORT='(.run // "") | test("reuse-kernel\\.sh\"? +report")'
RK_COPY='((.run // "") | test("stored-kernel") and (test("reuse-kernel") | not))'
RK_SAVE='(.uses // "") | startswith("actions/cache/save@")'

# rk_field FILE INDEX JQ_FILTER
rk_field() {
  wf_jq "$1" -c --argjson i "$2" ".jobs.build.steps[\$i] | $3"
}

# rk_condition FILE INDEX: the step's if:, spaces collapsed; empty if none.
rk_condition() {
  wf_jq "$1" --argjson i "$2" '.jobs.build.steps[$i].if // ""
    | tostring | gsub("\\s+"; " ") | gsub("^ | $"; "")'
}

# rk_exec_step FILE INDEX VALUES: run a step of job build in the sandbox of
# wf_sandbox, giving each ${{ expression }} that is a key of the JSON object
# VALUES that value.
rk_exec_step() {
  local copy="$TEST_ROOT/expanded.json"
  wf_json "$1" | jq --argjson values "$3" '
    walk(if type == "string" then
      gsub("\\$\\{\\{\\s*(?<e>[^}]*?)\\s*\\}\\}";
        .e as $e | $values[$e] // "${{ \($e) }}")
    else . end)' >"$copy" || return 1
  wf_exec_step "$copy" build "$2"
}

# rk_stub_script: stand in for scripts/reuse-kernel.sh in the sandbox.
rk_stub_script() {
  cat >"$WF_WS/scripts/reuse-kernel.sh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$WF_REC/reuse.args"
[[ "$1" == report ]] || echo "source=from-the-stub"
STUB
  chmod +x "$WF_WS/scripts/reuse-kernel.sh"
}
