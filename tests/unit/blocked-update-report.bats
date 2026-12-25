#!/usr/bin/env bats
# A new series that would lose an option, from prepare-kernel-update.sh to the
# issue: the blocked.txt that the real prepare script writes is given unchanged
# to the real report-kernel-update.sh.  The repository, the mirror and the make
# stub are those of prepare-kernel-update.bats; gh is the stub in
# tests/fixtures/kernel-update/gh.  Offline.

# status, output and stderr are set by run in the helpers of the same test.
# KP_REPO is read by kp_state.
# shellcheck disable=SC2030,SC2031,SC2034,SC2154

bats_require_minimum_version 1.5.0

RUN_URL=https://github.com/stub/stub/actions/runs/4242

setup_file() {
  load ../helpers/common
  load ../fixtures/update-linux/lib
  ul_make_keys
}

teardown_file() {
  load ../helpers/common
  load ../fixtures/update-linux/lib
  ul_kill_agents
}

setup() {
  load ../helpers/common
  load ../fixtures/update-linux/lib
  load ../fixtures/kernel-update/patches/lib
  common_setup
  ul_setup
  # ul_setup puts tests/stubs on PATH, whose git does nothing; these scripts need
  # the real git, so only the guix stub is kept.
  PATH=${PATH//"$REPO_ROOT/tests/stubs:"/}
  export PATH
  export GIT_CONFIG_NOSYSTEM=1
  stub_bin
  export PATH="$REPO_ROOT/tests/fixtures/kernel-update/gh:$PATH"
  export GH_STUB_ISSUES="$TEST_ROOT/issues.tsv"
  : >"$GH_STUB_ISSUES"
  export GH_TOKEN=stub-token
  unset GH_STUB_FAIL GH_STUB_FAIL_CLOSE
  OUT="$TEST_ROOT/out"
  PLAN="$TEST_ROOT/plan"
}

teardown() {
  common_teardown
}

# stub_bin: the guix stub, and the fixture make extended so that a release can
# drop options: after olddefconfig in linux-<v>, the names listed in
# $TEST_ROOT/dropped/<v> leave the configuration, as with a real Kconfig.
stub_bin() {
  mkdir -p "$TEST_ROOT/bin" "$TEST_ROOT/dropped"
  printf '#!/usr/bin/env bash\nexec "%s" "$@"\n' "$REPO_ROOT/tests/stubs/guix" \
    >"$TEST_ROOT/bin/guix"
  cat >"$TEST_ROOT/bin/make" <<EOS
#!/usr/bin/env bash
set -euo pipefail
"$UL_FIXTURE_DIR/bin/make" "\$@"
dir=.
args=("\$@")
for ((i = 0; i < \${#args[@]}; i++)); do
  [[ "\${args[i]}" != -C ]] || dir=\${args[i + 1]}
done
dropped="$TEST_ROOT/dropped/\${dir##*/linux-}"
if [[ " \$* " == *" olddefconfig "* && -f "\$dropped" ]]; then
  while IFS= read -r name; do
    sed -i "/^\$name=/d" "\$dir/.config"
  done <"\$dropped"
fi
EOS
  chmod +x "$TEST_ROOT/bin/guix" "$TEST_ROOT/bin/make"
  export PATH="$TEST_ROOT/bin:$PATH"
}

# prep_repo VERSION [ACCEPTED_OPTION...]: a committed repository packaging
# VERSION, with these accepted losses.
prep_repo() {
  local current=$1
  shift
  ul_make_repo "$current"
  # only option lines, as savedefconfig writes them
  cat >"$UL_DEFCONFIG" <<'EOS'
CONFIG_FIXTURE_EXISTING_A=y
CONFIG_FIXTURE_EXISTING_B=m
CONFIG_FIXTURE_EXISTING_C=y
CONFIG_LSM="landlock,yama"
EOS
  mkdir -p "$UL_REPO/ci" "$UL_REPO/keys/signatures"
  cp "$(ul_mirror_file "$current" tar.sign)" "$UL_REPO/keys/signatures/linux-$current.tar.sign"
  : >"$UL_REPO/ci/skipped-kernel-versions.txt"
  printf '# accepted losses\n' >"$UL_REPO/ci/accepted-lost-options.txt"
  (($# == 0)) || printf '%s\n' "$@" >>"$UL_REPO/ci/accepted-lost-options.txt"
  kp_git "$UL_REPO" init -q -b master
  kp_git "$UL_REPO" add -A
  kp_git "$UL_REPO" commit -q -m base
  KP_REPO=$UL_REPO
}

point_release() { # VERSION: same options as the packaged series
  UL_SYMBOLS='CONFIG_DEFAULT_BAR=y' ul_make_release "$1"
}

series_release() { # VERSION [OPTION...]: a new series that drops these options
  local version=$1
  shift
  ul_make_release "$version"
  (($# == 0)) || printf '%s\n' "$@" >"$TEST_ROOT/dropped/$version"
}

# report: the blocked series of $OUT/blocked.txt, as the workflow reports it.
report() {
  run --separate-stderr timeout 60 "$REPO_ROOT/scripts/report-kernel-update.sh" \
    stopped 7.4.1 prepare "$RUN_URL" maintained "$OUT/blocked.txt"
  echo "status=$status"
  echo "stdout: $output"
  echo "stderr: $stderr"
}

@test "CI-T384 the blocked.txt that prepare writes opens one issue for the series, once" {
  prep_repo 7.3.11
  point_release 7.3.12
  series_release 7.4.1 CONFIG_FIXTURE_EXISTING_B CONFIG_FIXTURE_EXISTING_C
  printf 'packaged 7.3.11\nstatus maintained\ncandidate series 7.4.1\ncandidate point 7.3.12\n' >"$PLAN"

  cd "$UL_REPO"
  run --separate-stderr timeout 120 "$UL_REPO/scripts/prepare-kernel-update.sh" \
    "$PLAN" "$OUT" </dev/null
  cd "$TEST_ROOT"
  echo "prepare: status=$status stderr: $stderr"
  [[ "$status" -eq 0 ]]
  cat "$OUT/blocked.txt"
  command grep -qw CONFIG_FIXTURE_EXISTING_B "$OUT/blocked.txt"
  command grep -qw CONFIG_FIXTURE_EXISTING_C "$OUT/blocked.txt"
  local before
  before=$(sha256sum "$OUT/blocked.txt")

  report
  [[ "$status" -eq 0 ]]
  [[ "$(cut -f3 "$GH_STUB_ISSUES")" == "linux series 7.4 update stopped" ]]
  local body
  body=$(cut -f5 "$GH_STUB_ISSUES")
  [[ "$body" == *CONFIG_FIXTURE_EXISTING_B* ]]
  [[ "$body" == *CONFIG_FIXTURE_EXISTING_C* ]]
  [[ "$body" != *CONFIG_FIXTURE_EXISTING_A* ]]

  report
  [[ "$status" -eq 0 ]]
  [[ "$(wc -l <"$GH_STUB_ISSUES")" -eq 1 ]]
  [[ "$(sha256sum "$OUT/blocked.txt")" == "$before" ]]
}
