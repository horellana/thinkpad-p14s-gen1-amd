#!/usr/bin/env bats
# kernel-build.yml as a whole, once reusing kernels and confirming them are both
# in it: the order of the jobs, and what the jobs after the build may take in.
# Every check is first run on tests/fixtures/confirm-kernel/workflow.yml, which
# it must accept, and on changed copies, which it must reject, then on the real
# workflow (WF_DIR overrides its directory).

# The jq and yq programs are single-quoted on purpose.
# shellcheck disable=SC2016

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  load ../fixtures/workflows/lib
  common_setup
  SAMPLE="$REPO_ROOT/tests/fixtures/confirm-kernel/workflow.yml"
  KBUILD="$WF_DIR/kernel-build.yml"
}

teardown() {
  common_teardown
}

# assert_check CHECK CHANGE...: CHECK accepts the sample, rejects each changed
# copy, and accepts kernel-build.yml.
assert_check() {
  local check=$1 change out="$TEST_ROOT/mutant.yml"
  shift
  "$check" "$SAMPLE" || { echo "$check rejects the sample" >&2; return 1; }
  for change in "$@"; do
    yq "$change" "$SAMPLE" >"$out" || return 1
    if cmp -s <(yq '.' "$SAMPLE") "$out"; then
      echo "the change changes nothing: $change" >&2
      return 1
    fi
    if "$check" "$out" >/dev/null 2>&1; then
      echo "$check accepts the sample changed by: $change" >&2
      return 1
    fi
  done
  wf_need "$KBUILD" && "$check" "$KBUILD"
}

# violations FILE PROGRAM: run the jq PROGRAM, which emits one line per
# violation; print them and fail if there is any.
violations() {
  local out
  out=$(wf_jq "$1" "$2") || return 1
  [[ -z "$out" ]] || { printf '%s: %s\n' "$(basename "$1")" "$out"; return 1; }
}

check_job_order() {
  violations "$1" '
    def needs($j): .jobs[$j].needs // [] | if type == "string" then [.] else . end;
    (select((.jobs | keys | sort) != ["build", "confirm", "publish"])
     | "the jobs are \(.jobs | keys | join(" "))"),
    (select(needs("build") != []) | "build waits for another job"),
    (select(needs("confirm") | index(["build"]) == null)
     | "confirm does not wait for build"),
    (select(needs("publish") | index(["confirm"]) == null)
     | "publish does not wait for confirm"),
    (.jobs | to_entries[]
     | select((.value.if // "" | tostring) | test("(always|failure|cancelled)\\s*\\("))
     | "job \(.key) runs whatever happened before it")'
}

# What confirm and publish take from elsewhere is this run's artifact "kernel".
check_only_the_kernel_taken_in() {
  violations "$1" '
    ("confirm", "publish") as $j
    | .jobs[$j] as $job
    | (select($job.steps == null) | "job \($j) has no steps of its own"),
      (($job.uses // empty), ($job.steps[]?.uses // empty)
       | select(test("cache"; "i")) | "job \($j): uses a cache: \(.)"),
      ($job.steps[]? | select(.with // {} | has("cache"))
       | "job \($j): asks an action to cache"),
      ($job | .. | strings | select(test("reuse-kernel"))
       | "job \($j): runs reuse-kernel.sh"),
      ($job.steps[]? | .run // empty
       | select(test("gh\\s+run\\s+download|gh\\s+api\\s.*artifacts"))
       | "job \($j): downloads an artifact by hand"),
      ($job.steps[]?
       | select((.uses // "")
                | test("artifact"; "i") and (test("^actions/upload-") | not))
       | select((.uses | startswith("actions/download-artifact@") | not)
                or .with.name != "kernel"
                or (.with | has("pattern") or has("artifact-ids")
                    or has("run-id") or has("repository")))
       | "job \($j): takes in something else than the artifact kernel")'
}

check_one_key_step() {
  local refs
  refs=$(wf_secret_refs "$1") || return 1
  jq -e 'length > 0
    and all(.[]; .path[0] == "jobs" and .path[1] == "publish"
                 and .path[2] == "steps" and .path[4] == "env")
    and ([.[] | .path[3]] | unique | length) == 1' <<<"$refs" >/dev/null || {
    echo "$(basename "$1"): the key is not in exactly one step of publish: $refs" >&2
    return 1
  }
  violations "$1" '.jobs | to_entries[] | select(.value.secrets == "inherit")
    | "job \(.key): secrets: inherit"'
}

@test "CI-T238 the jobs run build, then confirm, then publish" {
  assert_check check_job_order \
    'del(.jobs.confirm)' \
    '.jobs.extra = {"runs-on": "x", "steps": [{"run": "true"}]}' \
    '.jobs.build.needs = "publish"' \
    'del(.jobs.confirm.needs)' \
    '.jobs.publish.needs = "build"' \
    '.jobs.publish.if = "always()"' \
    '.jobs.confirm.if = "!cancelled()"'
}

@test "CI-T238 confirm and publish use no cache, no reused kernel and no artifact but the kernel" {
  local download='"uses": "actions/download-artifact@0000000000000000000000000000000000000000"'
  local restore='{"uses": "actions/cache/restore@0000000000000000000000000000000000000000"}'
  assert_check check_only_the_kernel_taken_in \
    ".jobs.confirm.steps += [$restore]" \
    ".jobs.publish.steps += [$restore]" \
    '.jobs.publish.steps += [{"uses": "actions/cache@0000000000000000000000000000000000000000"}]' \
    '.jobs.confirm.steps[1].with.cache = "true"' \
    '.jobs.confirm.steps += [{"run": "scripts/reuse-kernel.sh published x"}]' \
    '.jobs.publish.steps += [{"run": "scripts/reuse-kernel.sh stored x"}]' \
    '.jobs.confirm.steps[2].with.name = "verify-kernel-build"' \
    'del(.jobs.confirm.steps[2].with.name)' \
    '.jobs.confirm.steps[2].with.run-id = "1"' \
    ".jobs.publish.steps += [{$download, \"with\": {\"name\": \"stored-kernel\"}}]" \
    ".jobs.publish.steps += [{$download, \"with\": {\"pattern\": \"*\"}}]" \
    '.jobs.publish.steps += [{"run": "gh run download 1 -n other"}]'
}

@test "CI-T238 one step of publish holds the signing key and no other does" {
  local key='"${{ secrets.SUBSTITUTE_SIGNING_KEY }}"'
  assert_check check_one_key_step \
    ".jobs.publish.steps += [{\"run\": \"true\", \"env\": {\"K\": $key}}]" \
    ".jobs.confirm.steps[3].env.K = $key" \
    ".jobs.publish.env.K = $key" \
    ".env.K = $key" \
    '.jobs.publish.steps[0].run = "echo ${{ toJSON(secrets) }}"' \
    'del(.jobs.publish.steps[0].env.SIGNING_KEY)' \
    '.jobs.confirm.secrets = "inherit"'
}
