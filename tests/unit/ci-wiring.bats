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
