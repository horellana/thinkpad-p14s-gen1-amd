# shellcheck shell=bash
# The jq programs are single-quoted on purpose.
# shellcheck disable=SC2016
# Runs the jobs of kernel-update.yml (or SIM_WORKFLOW) on this machine, roughly as GitHub does:
# needs, if:, job and step outputs, artifacts and a fresh checkout and runner
# for every job. The repository is a local bare one, kernel.org, the site and
# the issues are stand-ins (sim/bin and sim/stubs), and nothing leaves the
# machine. Load after helpers/common and workflows/lib.
#
# Settings, read by sim_run:
#   SIM_EVENT_REF  the ref of the run (default refs/heads/master)
#   SIM_EVENT_NAME what started it (default schedule), with SIM_EVENT, a JSON
#                  object, as github.event (default {})
#   SIM_VARS       the repository variables, as a JSON object
#   SIM_FAIL       the job whose main script fails
#   SIM_CANCEL     the job that is cancelled while it waits
#   SIM_PREPARE    ok, blocked, only-blocked, fail, blocked-fail or hostile
#   SIM_VERSION    what prepare hands over as the version instead of the first
#                  candidate: the text of the file, or - for no file
#   SIM_BOOT       the exit status of the level A boot of the built kernel
#   SIM_SITE_DELAY how many requests for the new narinfo fail after the deploy
#   SIM_BIN        a directory of further stand-ins, before those of sim/bin
#   SIM_AFTER_JOB and SIM_AFTER_HOOK: a function to call after that job

SIM_FIXTURES="$WF_FIXTURES/sim"
SIM_SITE=https://horellana.github.io/thinkpad-p14s-gen1-amd
SIM_TOKEN=ghs_SimToken
SIM_BOT_MARKER=BOTKEY-MARKER-7c21
SIM_SITE_MARKER=SITEKEY-MARKER-9d44
SIM_OLD_HASH=0pn6rzv3zjjn0fy9n7lw9n3z7mrsddk5qkhk7ql73fgk80nv44w1
SIM_NEW_HASH=1m3bnsxz6rc3v4kq9y2lhj8cw0aifd5g7p1xw4zq8r2nk6md9vbs

sim_git() {
  git -c user.name=fixture -c user.email=fixture@example.invalid \
    -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"
}

# sim_setup_file: the bot's throwaway key, once per test file.
sim_setup_file() {
  local d=${BATS_FILE_TMPDIR:?}
  make_test_key "$d/bot" "Fixture Bot Key <bot-key@example.invalid>"
  GNUPGHOME="$d/bot" gpg --batch --armor --export-secret-keys |
    sed "/BEGIN PGP PRIVATE KEY BLOCK/a Comment: $SIM_BOT_MARKER" >"$d/bot.sec"
  GNUPGHOME="$d/bot" gpgconf --kill all >/dev/null 2>&1 || true
}

# sim_new: a fresh repository (master at 7.3.11, and the keyring branch), an
# empty site and no issues, with default settings.
sim_new() {
  local seed scm script
  SIM=$(mktemp -d "${TEST_ROOT:?}/sim.XXXXXX")
  export GIT_CONFIG_NOSYSTEM=1
  SIM_ORIGIN="$SIM/origin.git"
  seed="$SIM/seed"
  mkdir -p "$seed/channel/thinkpad-p14s-gen1-amd/packages/aux-files" \
    "$seed/keys/signatures" "$SIM/artifacts" "$SIM/live" "$SIM/rec"
  cp -a "$REPO_ROOT/scripts" "$REPO_ROOT/ci" "$seed/"
  cp -a "$REPO_ROOT"/keys/*.pub "$REPO_ROOT/keys/kernel-org.gpg" "$seed/keys/"
  cp "$REPO_ROOT/README.md" "$REPO_ROOT/.guix-channel" "$seed/"
  scm=channel/thinkpad-p14s-gen1-amd/packages/linux.scm
  sed -e "s/@VERSION@/7.3.11/" -e "s/@HASH@/$SIM_OLD_HASH/" \
    "$REPO_ROOT/tests/fixtures/kernel-update/patches/base/linux.scm.in" >"$seed/$scm"
  cp "$REPO_ROOT/tests/fixtures/kernel-update/patches/base/p14s-gen1-amd.defconfig" \
    "$seed/channel/thinkpad-p14s-gen1-amd/packages/aux-files/"
  echo sig >"$seed/keys/signatures/linux-7.3.11.tar.sign"
  : >"$seed/ci/skipped-kernel-versions.txt"

  # stand-ins for what needs Guix, the network or hours
  for script in prepare-kernel-update confirm-kernel export-kernel \
    make-substitute-site authenticate-channel verify update-linux reuse-kernel; do
    cp "$SIM_FIXTURES/stubs/$script.sh" "$seed/scripts/$script.sh"
  done
  cp "$SIM_FIXTURES/stubs/setup-guix.sh" "$seed/ci/setup-guix.sh"
  cp "$SIM_FIXTURES/stubs/run-level-a.sh" "$seed/scripts/vm/run-level-a.sh"
  # the real ones, with every call recorded
  for script in pick-kernel-update commit-kernel-update advance-channel \
    report-kernel-update; do
    mv "$seed/scripts/$script.sh" "$seed/scripts/$script.real.sh"
    cp "$SIM_FIXTURES/stubs/record.sh" "$seed/scripts/$script.sh"
  done
  cp "$SIM_FIXTURES/stubs/lib.bash" "$seed/scripts/sim-stub-lib.bash"
  chmod +x "$seed"/scripts/*.sh "$seed/scripts/vm/run-level-a.sh" "$seed/ci/setup-guix.sh"

  git init -q --bare -b master "$SIM_ORIGIN"
  git -C "$SIM_ORIGIN" config uploadpack.allowReachableSHA1InWant true
  git init -q -b master "$seed"
  sim_git -C "$seed" add -A -f
  sim_git -C "$seed" commit -q -m base
  SIM_BASE=$(git -C "$seed" rev-parse HEAD)
  git -C "$seed" push -q "$SIM_ORIGIN" master master:refs/heads/keyring

  : >"$SIM/log"
  : >"$SIM/issues.tsv"
  : >"$SIM/stub.log"
  sim_releases stable:7.3.12 stable:7.3.11
  SIM_EVENT_REF=refs/heads/master SIM_VARS='{}' SIM_FAIL='' SIM_CANCEL=''
  SIM_VERSION='' SIM_BOOT=0
  SIM_PREPARE=ok SIM_SITE_DELAY=0 SIM_AFTER_JOB='' SIM_AFTER_HOOK=''
}

# sim_releases MONIKER:VERSION[:eol]...: kernel.org's releases.json.
sim_releases() {
  jq -n '{latest_stable: {version: "9.9.9"},
          releases: [$ARGS.positional[] | split(":")
                     | {moniker: .[0], version: .[1], iseol: (.[2] == "eol")}]}' \
    --args "$@" >"$SIM/releases.json"
}

# sim_add_issue NUMBER TITLE: an open issue of the workflow.
sim_add_issue() {
  printf 'open\t%s\t%s\tapp/github-actions\t\n' "$1" "$2" >>"$SIM/issues.tsv"
}

# sim_master: the commit master of the repository is at.
sim_master() { git -C "$SIM_ORIGIN" rev-parse refs/heads/master; }

# sim_result JOB: success, failure, skipped or cancelled.
sim_result() { jq -r --arg j "$1" '.[$j].result // "absent"' "$SIM/needs.json"; }

# sim_output JOB NAME
sim_output() { jq -r --arg j "$1" --arg n "$2" '.[$j].outputs[$n] // ""' "$SIM/needs.json"; }

# sim_calls EVENT: the records of that event, one "job<TAB>head<TAB>args" line
# each, oldest first.
sim_calls() {
  awk -F '\t' -v e="$1" '$2 == e { print $1 "\t" $3 "\t" $4 }' "$SIM/log"
}

# sim_jobs_that EVENT: the jobs that recorded it, on one line, sorted.
sim_jobs_that() { sim_calls "$1" | cut -f1 | sort -u | paste -sd ' '; }

# sim_heads_of JOB: every commit a script of that job ran at.
sim_heads_of() { awk -F '\t' -v j="$1" '$1 == j && $3 != "" { print $3 }' "$SIM/log" | sort -u; }

# sim_dump: what happened, for a failing test.
sim_dump() {
  echo "--- jobs"
  jq -c 'map_values(.result)' "$SIM/needs.json" 2>/dev/null
  echo "--- calls"
  cut -c1-300 "$SIM/log"
  echo "--- output of the steps"
  tail -n 60 "$SIM/steps.log" 2>/dev/null
}

# ------------------------------------------------------------------- engine

_sim_jq() { # PROGRAM, with the workflow on $wf and the context on $ctx
  jq -n -L "$SIM_FIXTURES" --slurpfile wf "$SIM/workflow.json" \
    --slurpfile ctx "$SIM/ctx.json" \
    "include \"expr\"; \$wf[0] as \$wf | \$ctx[0] as \$ctx | $1" "${@:2}"
}

_sim_ctx() { # JQ_UPDATE [JQ_ARGS...]
  local program=$1
  shift
  jq "$@" "$program" "$SIM/ctx.json" >"$SIM/ctx.new" &&
    mv "$SIM/ctx.new" "$SIM/ctx.json"
}

# name=value and name<<DELIMITER lines of an output or env file, as JSON.
_sim_pairs() {
  jq -Rs 'reduce (split("\n") | .[]) as $l ({o: {}, k: null, d: null, v: []};
    if .k != null then
      if $l == .d then .o[.k] = (.v | join("\n")) | .k = null | .v = []
      else .v += [$l] end
    elif ($l | test("^[^=]+<<.+$")) then
      ($l | capture("^(?<k>[^<=]+)<<(?<d>.+)$")) as $c | .k = $c.k | .d = $c.d
    elif ($l | contains("=")) then
      ($l | index("=")) as $i | .o[$l[:$i]] = $l[$i + 1:]
    else . end) | .o' "$1"
}

# sim_run: run the workflow once. The results are in needs.json.
sim_run() {
  local file="$WF_DIR/${SIM_WORKFLOW:-kernel-update.yml}" jobs job
  wf_need "$file" || return 1
  wf_json "$file" >"$SIM/workflow.json" || return 1
  : >"$SIM/steps.log"
  echo '{}' >"$SIM/needs.json"
  rm -rf "$SIM/artifacts" && mkdir -p "$SIM/artifacts"
  jobs=$(jq -r '.jobs | keys_unsorted[]' "$SIM/workflow.json")
  local pending="$jobs" left progressed
  while [[ -n "$pending" ]]; do
    left='' progressed=0
    for job in $pending; do
      if [[ "$(jq -r --arg j "$job" --slurpfile ran "$SIM/needs.json" '
          .jobs[$j].needs // [] | if type == "string" then [.] else . end
          | all(.[]; . as $n | $ran[0] | has($n))' "$SIM/workflow.json")" == true ]]; then
        _sim_job "$job" || return 1
        progressed=1
        if [[ "$job" == "$SIM_AFTER_JOB" ]]; then
          "$SIM_AFTER_HOOK" || return 1
        fi
      else
        left+=" $job"
      fi
    done
    ((progressed)) || { echo "sim: the needs of $left cannot be met" >&2; return 1; }
    pending=$left
  done
}

# _sim_job JOB
_sim_job() {
  local job=$1 run before
  if [[ "$(jq -r --arg j "$job" '.jobs[$j] | has("uses") or has("strategy")
      or has("container") or has("services")' "$SIM/workflow.json")" == true ]]; then
    echo "sim: job $job uses a matrix, container or reusable workflow" >&2
    return 1
  fi
  JOBDIR="$SIM/jobs/$job"
  rm -rf "$JOBDIR"
  mkdir -p "$JOBDIR/ws" "$JOBDIR/temp" "$JOBDIR/home"
  : >"$JOBDIR/env"
  : >"$JOBDIR/path"
  echo 0 >"$JOBDIR/clock"

  # the context of the job's if:, its needs and every ancestor's results
  jq -n --arg j "$job" --slurpfile wf "$SIM/workflow.json" \
    --slurpfile ran "$SIM/needs.json" --argjson vars "$SIM_VARS" \
    --arg ref "$SIM_EVENT_REF" --arg sha "$SIM_BASE" --arg token "$SIM_TOKEN" \
    --arg temp "$JOBDIR/temp" --arg ws "$JOBDIR/ws" \
    --arg name "${SIM_EVENT_NAME:-schedule}" --argjson event "${SIM_EVENT:-null}" '
    def direct($n): $wf[0].jobs[$n].needs // []
      | if type == "string" then [.] else . end;
    def ancestors($n): direct($n)[] | ., ancestors(.);
    [ancestors($j)] | unique as $up
    | {github: {sha: $sha, ref: $ref, ref_name: ($ref | sub("^refs/heads/"; "")),
                ref_type: "branch", event_name: $name, event: ($event // {}), token: $token,
                repository: "owner/repo", repository_owner: "owner",
                server_url: "https://github.com", run_id: "4242",
                run_attempt: "1", workspace: $ws, job: $j},
       runner: {temp: $temp, os: "Linux"},
       vars: $vars, secrets: {GITHUB_TOKEN: $token}, env: {},
       needs: ([direct($j)[] | {(.): $ran[0][.]}] | add // {}),
       steps: {}, job: {status: "success"},
       status: {success: all($up[]; $ran[0][.].result == "success"),
                failure: any($up[]; $ran[0][.].result == "failure")}}' \
    >"$SIM/ctx.json" || return 1

  run=$(_sim_jq '$wf.jobs[$j].if | condition($ctx)' --arg j "$job") || {
    echo "sim: cannot evaluate the if: of job $job" >&2
    return 1
  }
  if [[ "$run" != true ]]; then
    _sim_finish "$job" skipped '{}'
    return
  fi
  if [[ "$job" == "$SIM_CANCEL" ]]; then
    _sim_finish "$job" cancelled '{}'
    return
  fi

  # the secrets of the job's environment only
  local environment
  environment=$(jq -r --arg j "$job" '.jobs[$j].environment // ""
    | if type == "object" then .name else . end' "$SIM/workflow.json")
  case "$environment" in
    channel-updates)
      _sim_ctx '.secrets.KERNEL_UPDATE_SIGNING_KEY = $k' --rawfile k "$BATS_FILE_TMPDIR/bot.sec"
      ;;
    substitutes)
      _sim_ctx '.secrets.SUBSTITUTE_SIGNING_KEY = $k' \
        --arg k $'(private-key\n  (ecc (d #'"$SIM_SITE_MARKER"$'# "a  b")))'
      ;;
  esac
  _sim_ctx '.status = {success: true, failure: false}'

  before=$(git -C "$SIM_ORIGIN" for-each-ref)
  local i count failed=0
  count=$(jq --arg j "$job" '.jobs[$j].steps | length' "$SIM/workflow.json")
  for ((i = 0; i < count; i++)); do
    if ((failed)); then
      _sim_ctx '.status = {success: false, failure: true} | .job.status = "failure"'
    fi
    STEP_FAILED=$failed
    _sim_step "$job" "$i"
    case $? in
      0) ;;
      1) failed=1 ;;
      *) echo "sim: cannot run step $i of job $job" >&2; return 1 ;;
    esac
  done
  if [[ "$(git -C "$SIM_ORIGIN" for-each-ref)" != "$before" ]]; then
    printf '%s\trefs-changed\t\t\n' "$job" >>"$SIM/log"
  fi

  if ((failed)); then
    _sim_ctx '.status = {success: false, failure: true}'
  else
    _sim_ctx '.status = {success: true, failure: false}'
  fi
  local outputs
  outputs=$(_sim_jq '($wf.jobs[$j].outputs // {}) | with_entries(.value |= interpolate($ctx))' \
    --arg j "$job") || { echo "sim: cannot evaluate the outputs of job $job" >&2; return 1; }
  if ((failed)); then
    _sim_finish "$job" failure "$outputs"
  else
    _sim_finish "$job" success "$outputs"
  fi
}

_sim_finish() { # JOB RESULT OUTPUTS
  jq --arg j "$1" --arg r "$2" --argjson o "$3" '.[$j] = {result: $r, outputs: $o}' \
    "$SIM/needs.json" >"$SIM/needs.new" && mv "$SIM/needs.new" "$SIM/needs.json"
}

# _sim_step JOB INDEX: 0 passed or not run, 1 failed, 2 the sim cannot run it.
# jq is started only for what the step has: most of a run's time is jq.
_sim_step() {
  local job=$1 i=$2 step run=true rc=0 id uses has_if has_env coe
  step=(--arg j "$job" --argjson i "$i")
  IFS=$'\x1f' read -r id uses has_if has_env coe < <(jq -r "${step[@]}" '
    . as $wf | .jobs[$j].steps[$i]
    | [.id // "", has("uses"), has("if"),
       ($wf.env != null or $wf.jobs[$j].env != null or has("env")),
       .["continue-on-error"] == true]
    | map(tostring) | join("\u001f")' "$SIM/workflow.json")

  # env: of the workflow, the job and the step, later ones seeing earlier ones
  if [[ "$has_env" == true || -s "$JOBDIR/env" ]]; then
    local env_file
    env_file=$(_sim_pairs "$JOBDIR/env") || return 2
    _sim_ctx '.env = $e' --argjson e "$env_file"
    _sim_jq '
      reduce ($wf.env, $wf.jobs[$j].env, $wf.jobs[$j].steps[$i].env | . // {}) as $m
        ($ctx; . as $seen | .env += ($m | with_entries(.value |= interpolate($seen))))' \
      "${step[@]}" >"$SIM/ctx.new" || return 2
    mv "$SIM/ctx.new" "$SIM/ctx.json"
  fi

  if [[ "$has_if" == true ]]; then
    run=$(_sim_jq '$wf.jobs[$j].steps[$i].if | condition($ctx)' "${step[@]}") || return 2
  elif [[ "$STEP_FAILED" == 1 ]]; then
    run=false
  fi
  if [[ "$run" != true ]]; then
    [[ -z "$id" ]] || _sim_ctx '.steps[$id] = {outputs: {}, outcome: "skipped",
      conclusion: "skipped"}' --arg id "$id"
    return 0
  fi

  # that the step given the bot's key ran at all
  if [[ "$has_env" == true ]] && [[ "$(jq -r "${step[@]}" \
    '[.jobs[$j].steps[$i].env // {} | .[] | tostring
      | test("secrets\\.KERNEL_UPDATE_SIGNING_KEY")] | any' "$SIM/workflow.json")" == true ]]; then
    printf '%s\tkey-step\t\t\n' "$job" >>"$SIM/log"
  fi
  # and the same of the substitute key
  if [[ "$has_env" == true ]] && [[ "$(jq -r "${step[@]}" \
    '[.jobs[$j].steps[$i].env // {} | .[] | tostring
      | test("secrets\\.SUBSTITUTE_SIGNING_KEY")] | any' "$SIM/workflow.json")" == true ]]; then
    printf '%s\tsite-key-step\t\t\n' "$job" >>"$SIM/log"
  fi

  : >"$JOBDIR/output"
  if [[ "$uses" == true ]]; then
    _sim_action "$job" "$i" >>"$SIM/steps.log" 2>&1 || rc=$?
    ((rc < 2)) || { tail -n 20 "$SIM/steps.log" >&2; return 2; }
  else
    _sim_script "$job" "$i" >>"$SIM/steps.log" 2>&1 || rc=$?
    ((rc == 0)) || { echo "sim: step $i of $job exited with $rc" >>"$SIM/steps.log"; rc=1; }
  fi

  local outcome=success
  ((rc == 0)) || outcome=failure
  if [[ -n "$id" ]]; then
    local outputs
    outputs=$(_sim_pairs "$JOBDIR/output") || return 2
    _sim_ctx '.steps[$id] = {outputs: $o, outcome: $r, conclusion: $r}' \
      --arg id "$id" --argjson o "$outputs" --arg r "$outcome"
  fi
  [[ "$coe" != true ]] || return 0
  return "$rc"
}

_sim_script() { # JOB INDEX
  local job=$1 i=$2 script="$JOBDIR/step.sh" shell dir pair limit path=''
  local -a flags=(-e) envs=()
  local SIM_REAL_TIMEOUT
  SIM_REAL_TIMEOUT=$(command -v timeout)
  _sim_jq '$wf.jobs[$j].steps[$i].run | interpolate($ctx)' -r \
    --arg j "$job" --argjson i "$i" >"$script" || return 1
  shell=$(jq -r --arg j "$job" --argjson i "$i" \
    '.jobs[$j].steps[$i].shell // .jobs[$j].defaults.run.shell // .defaults.run.shell // ""' \
    "$SIM/workflow.json")
  [[ "$shell" != bash ]] || flags=(-eo pipefail)
  dir=$(_sim_jq '$wf.jobs[$j].steps[$i]["working-directory"] // "" | interpolate($ctx)' -r \
    --arg j "$job" --argjson i "$i") || return 1
  while IFS= read -r -d '' pair; do envs+=("$pair"); done < <(
    jq -j '.env | to_entries[] | "\(.key)=\(.value)\u0000"' "$SIM/ctx.json")
  while IFS= read -r pair; do [[ -z "$pair" ]] || path+="$pair:"; done <"$JOBDIR/path"
  limit=$(jq -r --arg j "$job" '.jobs[$j]["timeout-minutes"] // 360 | . * 60' \
    "$SIM/workflow.json")
  cat >"$SIM/gitconfig" <<CONFIG
[url "file://$SIM_ORIGIN"]
	insteadOf = https://github.com/owner/repo.git
	insteadOf = https://github.com/owner/repo
	insteadOf = https://x-access-token:$SIM_TOKEN@github.com/owner/repo.git
	insteadOf = https://x-access-token:$SIM_TOKEN@github.com/owner/repo
[protocol "file"]
	allow = always
CONFIG
  (
    cd "$JOBDIR/ws/$dir" || exit 1
    unset GIT_CONFIG_NOSYSTEM GNUPGHOME GH_TOKEN GITHUB_TOKEN
    exec env HOME="$JOBDIR/home" XDG_CACHE_HOME="$JOBDIR/home/.cache" \
      PATH="$path${SIM_BIN:+$SIM_BIN:}$SIM_FIXTURES/bin:$PATH" \
      API_SOURCE="$SIM_FIXTURES/listing" API_LOG="$SIM/api.log" \
      API_TOKEN="$SIM_TOKEN" GITHUB_API_URL=https://api.github.com \
      GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$SIM/gitconfig" \
      CI=true GITHUB_ACTIONS=true RUNNER_TEMP="$JOBDIR/temp" \
      GITHUB_WORKSPACE="$JOBDIR/ws" GITHUB_REPOSITORY=owner/repo \
      GITHUB_REPOSITORY_OWNER=owner GITHUB_SERVER_URL=https://github.com \
      GITHUB_REF="$SIM_EVENT_REF" GITHUB_REF_NAME="${SIM_EVENT_REF#refs/heads/}" \
      GITHUB_SHA="$SIM_BASE" GITHUB_RUN_ID=4242 GITHUB_RUN_ATTEMPT=1 \
      GITHUB_EVENT_NAME="${SIM_EVENT_NAME:-schedule}" GITHUB_JOB="$job" \
      GITHUB_OUTPUT="$JOBDIR/output" GITHUB_ENV="$JOBDIR/env" \
      GITHUB_PATH="$JOBDIR/path" GITHUB_STEP_SUMMARY="$JOBDIR/summary" \
      BASH_ENV="$SIM_FIXTURES/bash-env" \
      SIM="$SIM" SIM_JOB="$job" SIM_JOBDIR="$JOBDIR" SIM_ORIGIN="$SIM_ORIGIN" \
      SIM_FAIL="$SIM_FAIL" SIM_PREPARE="$SIM_PREPARE" SIM_SITE="$SIM_SITE" \
      SIM_VERSION="$SIM_VERSION" SIM_BOOT="$SIM_BOOT" \
      SIM_SITE_DELAY="$SIM_SITE_DELAY" SIM_JOB_LIMIT="$limit" \
      SIM_NEW_HASH="$SIM_NEW_HASH" SIM_FIXTURES="$SIM_FIXTURES" \
      SIM_GH="$REPO_ROOT/tests/fixtures/kernel-update/gh/gh" \
      STUB_LOG="$SIM/stub.log" GH_STUB_ISSUES="$SIM/issues.tsv" \
      "${envs[@]}" "$SIM_REAL_TIMEOUT" -k 5 60 bash "${flags[@]}" "$script" </dev/null
  )
}

# The actions a kernel update can use. 2 means the sim does not know it.
_sim_action() { # JOB INDEX
  local job=$1 i=$2 uses with
  uses=$(jq -r --arg j "$job" --argjson i "$i" '.jobs[$j].steps[$i].uses | sub("@.*"; "")' \
    "$SIM/workflow.json")
  with=$(_sim_jq '$wf.jobs[$j].steps[$i].with // {} | with_entries(.value |= interpolate($ctx))' \
    --arg j "$job" --argjson i "$i") || return 2
  case "$uses" in
    actions/checkout) _sim_checkout "$with" ;;
    actions/upload-artifact) _sim_upload "$with" ;;
    actions/download-artifact) _sim_download "$with" ;;
    actions/upload-pages-artifact) _sim_upload_pages "$with" ;;
    actions/deploy-pages) _sim_deploy ;;
    *) echo "sim: unsupported action: $uses"; return 2 ;;
  esac
}

_sim_with() { jq -r --arg k "$2" --arg d "${3-}" '.[$k] // $d | if . == "" then $d else . end' <<<"$1"; }

_sim_abs() { # PATH: relative ones are in the workspace
  case "$1" in
    /*) printf '%s\n' "$1" ;;
    *) printf '%s\n' "$JOBDIR/ws/$1" ;;
  esac
}

_sim_checkout() {
  local with=$1 ref depth dir
  ref=$(_sim_with "$with" ref "$SIM_BASE")
  depth=$(_sim_with "$with" fetch-depth 1)
  dir=$(_sim_abs "$(_sim_with "$with" path .)")
  printf '%s\tcheckout\t\t%s\n' "$job" "$ref" >>"$SIM/log" 2>/dev/null || true
  git init -q "$dir" || return 1
  git -C "$dir" remote add origin "file://$SIM_ORIGIN" || return 1
  if [[ "$depth" == 0 ]]; then
    git -C "$dir" fetch -q origin '+refs/heads/*:refs/remotes/origin/*' || return 1
    case "$ref" in
      master | refs/heads/master) ref=origin/master ;;
    esac
    git -C "$dir" checkout -q --detach "$ref" || return 1
  else
    git -C "$dir" fetch -q --depth="$depth" origin "$ref" || return 1
    git -C "$dir" checkout -q --detach FETCH_HEAD || return 1
  fi
}

_sim_upload() {
  local with=$1 name dest line common found=() match
  name=$(_sim_with "$with" name artifact)
  dest="$SIM/artifacts/$name"
  while IFS= read -r line; do
    line=${line#"${line%%[![:space:]]*}"}
    line=${line%"${line##*[![:space:]]}"}
    [[ -n "$line" && "$line" != '!'* ]] || continue
    while IFS= read -r match; do
      [[ ! -e "$match" ]] || found+=("$(realpath -m -- "$match")")
    done < <(compgen -G "$(_sim_abs "$line")" || true)
  done <<<"$(_sim_with "$with" path)"
  if ((${#found[@]} == 0)); then
    echo "sim: nothing to upload as $name"
    [[ "$(_sim_with "$with" if-no-files-found warn)" != error ]]
    return
  fi
  if [[ -e "$dest" && "$(_sim_with "$with" overwrite false)" != true ]]; then
    echo "sim: artifact $name exists already"
    return 1
  fi
  rm -rf "$dest" && mkdir -p "$dest"
  if ((${#found[@]} == 1)) && [[ -d "${found[0]}" ]]; then
    cp -R "${found[0]}/." "$dest/"
  else
    common=$(dirname "${found[0]}")
    for match in "${found[@]}"; do
      while [[ "$match" != "$common"/* ]]; do common=$(dirname "$common"); done
    done
    for match in "${found[@]}"; do
      (cd "$common" && cp -R --parents "${match#"$common"/}" "$dest/")
    done
  fi
}

_sim_download() {
  local with=$1 name pattern dest dir merge
  name=$(_sim_with "$with" name)
  dest=$(_sim_abs "$(_sim_with "$with" path .)")
  if [[ -n "$name" ]]; then
    [[ -d "$SIM/artifacts/$name" ]] || { echo "sim: no artifact $name"; return 1; }
    mkdir -p "$dest" && cp -R "$SIM/artifacts/$name/." "$dest/"
    return
  fi
  pattern=$(_sim_with "$with" pattern '*')
  merge=$(_sim_with "$with" merge-multiple false)
  mkdir -p "$dest"
  for dir in "$SIM/artifacts"/*; do
    # shellcheck disable=SC2053 # a glob on purpose
    [[ -d "$dir" && ${dir##*/} == $pattern ]] || continue
    if [[ "$merge" == true ]]; then
      cp -R "$dir/." "$dest/"
    else
      mkdir -p "$dest/${dir##*/}" && cp -R "$dir/." "$dest/${dir##*/}/"
    fi
  done
}

_sim_upload_pages() {
  local path
  path=$(_sim_abs "$(_sim_with "$1" path _site/)")
  [[ -d "$path" ]] || { echo "sim: no site in $path"; return 1; }
  rm -rf "${SIM:?}/pages" && cp -R "$path" "$SIM/pages"
  rm -f "$SIM/pages-listed" "$SIM/pages-requests"
}

_sim_deploy() {
  [[ -d "$SIM/pages" ]] || { echo "sim: no site to deploy"; return 1; }
  [[ -e "$SIM/pages-listed" ]] ||
    { echo "sim: No artifacts named github-pages were found"; return 1; }
  cp -R "$SIM/pages/." "$SIM/live/"
  printf '%s\tdeploy\t\t\n' "$job" >>"$SIM/log"
}
