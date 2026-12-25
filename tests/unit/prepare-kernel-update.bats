#!/usr/bin/env bats
# scripts/prepare-kernel-update.sh PLAN_FILE OUT_DIR: turns the picker's plan
# into OUT_DIR/update.patch and OUT_DIR/version, or blocked.txt when a new series
# would lose an option.  It runs the real update-linux.sh, compare and check
# scripts in a throwaway git repository, against the mirror of the update-linux
# fixtures (stubbed guix, fixture make and curl, real git).

# status, output and stderr are set by run in the helpers of the same test.
# KP_REPO is read by kp_state.
# shellcheck disable=SC2030,SC2031,SC2034

bats_require_minimum_version 1.5.0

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
  # ul_setup puts tests/stubs on PATH, whose git does nothing; this script needs
  # the real git, so only the guix stub is kept.
  PATH=${PATH//"$REPO_ROOT/tests/stubs:"/}
  export PATH
  export GIT_CONFIG_NOSYSTEM=1
  stub_bin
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

# write_plan STATUS [series VERSION] [point VERSION]: the picker's output.
write_plan() {
  printf 'packaged 7.3.11\nstatus %s\n' "$1" >"$PLAN"
  shift
  while (($# > 0)); do
    printf 'candidate %s %s\n' "$1" "$2" >>"$PLAN"
    shift 2
  done
}

prepare() {
  if [[ ! -x "$UL_REPO/scripts/prepare-kernel-update.sh" ]]; then
    echo "scripts/prepare-kernel-update.sh does not exist yet (or is not executable)" >&2
    return 1
  fi
  cd "$UL_REPO" || return 1
  run --separate-stderr timeout 120 "$UL_REPO/scripts/prepare-kernel-update.sh" \
    "$PLAN" "$OUT" </dev/null
  cd "$TEST_ROOT" || return 1
  echo "status=$status"
  echo "stdout: $output"
  echo "stderr: $stderr"
}

out_files() {
  [[ ! -d "$OUT" ]] || ls -A "$OUT"
}

# assert_patch VERSION [PATH...]: OUT holds a patch and VERSION; the real check
# accepts the patch; applied to HEAD it changes linux.scm, adds the signature of
# VERSION and changes the further PATHs, and nothing else.  The patched tree is
# left in $APPLIED.
assert_patch() {
  local version=$1
  shift
  [[ "$status" -eq 0 ]]
  [[ "$(cat "$OUT/version")" == "$version" ]]
  [[ -s "$OUT/update.patch" ]]
  "$UL_REPO/scripts/check-kernel-update.sh" "$OUT/update.patch" "$version"

  APPLIED=$(mktemp -d "$TEST_ROOT/applied.XXXXXX")
  git clone -q "$UL_REPO" "$APPLIED"
  git -C "$APPLIED" apply --index "$OUT/update.patch"
  local changed
  changed=$(git -C "$APPLIED" diff --cached --name-only | sort)
  echo "changed: $changed"
  [[ "$changed" == "$(printf '%s\n' "$UL_PKG_DIR/linux.scm" \
    "keys/signatures/linux-$version.tar.sign" "$@" | sort)" ]]
  command grep -qxF "(define %linux-version \"$version\")" "$APPLIED/$UL_PKG_DIR/linux.scm"
  command grep -qxF "(define %linux-hash \"$(ul_expected_hash "$version")\")" \
    "$APPLIED/$UL_PKG_DIR/linux.scm"
  cmp "$APPLIED/keys/signatures/linux-$version.tar.sign" "$(ul_mirror_file "$version" tar.sign)"
}

# assert_blocked VERSION OPTION...: blocked.txt names the refused series and
# every lost option, and no option that the series keeps.
assert_blocked() {
  local version=$1 name
  shift
  cat "$OUT/blocked.txt"
  command grep -qF "$version" "$OUT/blocked.txt"
  for name in "$@"; do
    command grep -qw "$name" "$OUT/blocked.txt"
  done
  run command grep -w CONFIG_FIXTURE_EXISTING_A "$OUT/blocked.txt"
  [[ "$status" -eq 1 ]]
}

# assert_failed_without_patch VERSION: exit 1 after trying to download VERSION,
# and no patch.
assert_failed_without_patch() {
  [[ "$status" -eq 1 ]]
  [[ -n "$stderr" ]]
  command grep -q "^curl .*linux-${1//./\\.}\\.tar" "$STUB_LOG"
  [[ ! -e "$OUT/update.patch" ]]
}

@test "CI-T390 a point release becomes a patch that the signing check accepts" {
  prep_repo 7.3.11
  point_release 7.3.12
  write_plan maintained point 7.3.12

  prepare
  assert_patch 7.3.12
  [[ "$(out_files)" == $'update.patch\nversion' ]]
}

@test "CI-T390 an output directory that exists and is empty is used" {
  prep_repo 7.3.11
  point_release 7.3.12
  write_plan maintained point 7.3.12
  mkdir "$OUT"

  prepare
  assert_patch 7.3.12
  [[ "$(out_files)" == $'update.patch\nversion' ]]
}

@test "CI-T390 preparing an update never builds the kernel" {
  prep_repo 7.3.11 CONFIG_FIXTURE_EXISTING_B
  point_release 7.3.12
  series_release 7.4.1 CONFIG_FIXTURE_EXISTING_B

  write_plan maintained point 7.3.12
  prepare
  assert_patch 7.3.12
  run command grep -E '^guix build( |$)' "$STUB_LOG"
  [[ "$status" -eq 1 ]]

  rm -rf "${OUT:?}"
  write_plan maintained series 7.4.1
  prepare
  assert_patch 7.4.1 "$UL_PKG_DIR/aux-files/p14s-gen1-amd.defconfig"
  run command grep -E '^guix build( |$)' "$STUB_LOG"
  [[ "$status" -eq 1 ]]
}

# assert_plan_refused: exit 1, no patch and nothing downloaded.
assert_plan_refused() {
  rm -rf "${OUT:?}"
  : >"$STUB_LOG"
  prepare
  [[ "$status" -eq 1 ]]
  [[ -n "$stderr" ]]
  [[ ! -e "$OUT/update.patch" ]]
  run command grep -E '^curl ' "$STUB_LOG"
  [[ "$status" -eq 1 ]]
}

# The valid candidates of each bad plan are on the mirror, so acting on the
# lines that can be read would succeed.
@test "CI-T390 a plan without a candidate or malformed is refused before anything is fetched" {
  prep_repo 7.3.11
  point_release 7.3.12
  point_release 7.3.13
  series_release 7.4.1

  echo "no candidate"
  write_plan maintained
  assert_plan_refused

  echo "missing plan file"
  rm -f "${PLAN:?}"
  assert_plan_refused

  echo "empty plan file"
  : >"$PLAN"
  assert_plan_refused

  local line
  for line in 'surprise' 'candidate minor 7.3.13' 'candidate point' \
    'candidate point 7.3.13 7.3.12'; do
    echo "unknown line: $line"
    write_plan maintained point 7.3.12
    printf '%s\n' "$line" >>"$PLAN"
    assert_plan_refused
  done

  local version
  # shellcheck disable=SC2016 # the values are hostile text, not expansions
  for version in 7.3.0 07.3.12 7.3.12-rc1 ../7.3.12 '7.3.12;id' '$(id)' 7.3.12345; do
    echo "invalid version: $version"
    write_plan maintained point "$version"
    assert_plan_refused
    write_plan maintained series 7.4.1 point "$version"
    assert_plan_refused
  done

  echo "three candidates"
  write_plan maintained series 7.4.1 point 7.3.12 point 7.3.13
  assert_plan_refused

  # control: the same repository and mirror with a well-formed plan
  rm -rf "${OUT:?}"
  write_plan maintained point 7.3.12
  prepare
  assert_patch 7.3.12
}

@test "CI-T391 a blocked series gives way to the point release without leaving a trace in it" {
  prep_repo 7.3.11
  point_release 7.3.12
  series_release 7.4.1 CONFIG_FIXTURE_EXISTING_B
  write_plan maintained series 7.4.1 point 7.3.12

  prepare
  assert_patch 7.3.12
  [[ "$(out_files)" == $'blocked.txt\nupdate.patch\nversion' ]]
  run command grep -E '7\.4\.1|NEW_SYMBOL_FOO|defconfig' "$OUT/update.patch"
  [[ "$status" -eq 1 ]]
  assert_blocked 7.4.1 CONFIG_FIXTURE_EXISTING_B
}

@test "CI-T391 one unaccepted loss blocks the series although another is accepted" {
  prep_repo 7.3.11 CONFIG_FIXTURE_EXISTING_C
  point_release 7.3.12
  series_release 7.4.1 CONFIG_FIXTURE_EXISTING_B CONFIG_FIXTURE_EXISTING_C
  write_plan maintained series 7.4.1 point 7.3.12

  prepare
  assert_patch 7.3.12
  assert_blocked 7.4.1 CONFIG_FIXTURE_EXISTING_B
}

@test "CI-T392 a blocked series with no point release exits 3 and leaves no patch" {
  prep_repo 7.3.11
  series_release 7.4.1 CONFIG_FIXTURE_EXISTING_B CONFIG_FIXTURE_EXISTING_C
  write_plan ended series 7.4.1

  prepare
  [[ "$status" -eq 3 ]]
  [[ "$(out_files)" == blocked.txt ]]
  assert_blocked 7.4.1 CONFIG_FIXTURE_EXISTING_B CONFIG_FIXTURE_EXISTING_C
}

# The accepted list has a malformed line, so the comparison itself fails: that is
# neither an accepted nor a blocked series.
@test "CI-T392 a comparison that fails ends the run without trying another candidate" {
  prep_repo 7.3.11 CONFIG_FIXTURE_EXISTING_B=y
  point_release 7.3.12
  series_release 7.4.1 CONFIG_FIXTURE_EXISTING_B
  write_plan maintained series 7.4.1 point 7.3.12

  prepare
  assert_failed_without_patch 7.4.1
  run command grep -E '^curl .*linux-7\.3\.12\.tar' "$STUB_LOG"
  [[ "$status" -eq 1 ]]
}

# The point release of the plan is not on the mirror, so preparing it as well
# would fail the run.
@test "CI-T393 a series whose losses are accepted is taken instead of the point release" {
  prep_repo 7.3.11 CONFIG_FIXTURE_EXISTING_B
  # DEFAULT_BAR is not set by the defconfig: losing it needs no acceptance
  series_release 7.4.1 CONFIG_FIXTURE_EXISTING_B CONFIG_DEFAULT_BAR
  write_plan maintained series 7.4.1 point 7.3.12
  local defconfig=$UL_PKG_DIR/aux-files/p14s-gen1-amd.defconfig

  prepare
  assert_patch 7.4.1 "$defconfig"
  [[ "$(out_files)" == $'update.patch\nversion' ]]
  command grep -qx 'CONFIG_NEW_SYMBOL_FOO=y' "$APPLIED/$defconfig"
  command grep -qx 'CONFIG_FIXTURE_EXISTING_A=y' "$APPLIED/$defconfig"
  run command grep -E '^CONFIG_FIXTURE_EXISTING_B=' "$APPLIED/$defconfig"
  [[ "$status" -eq 1 ]]
}

@test "CI-T394 a point release that fails its signature yields no patch" {
  prep_repo 7.3.11
  point_release 7.3.12
  ul_tamper_release 7.3.12
  write_plan maintained point 7.3.12

  prepare
  assert_failed_without_patch 7.3.12
}

@test "CI-T394 a series that cannot be downloaded yields no patch" {
  prep_repo 7.3.11
  point_release 7.3.12
  write_plan maintained series 7.4.1 point 7.3.12

  prepare
  assert_failed_without_patch 7.4.1
}

@test "CI-T394 a series whose configuration step fails yields no patch" {
  prep_repo 7.3.11
  point_release 7.3.12
  UL_FAIL_OLDDEFCONFIG=1 series_release 7.4.1
  write_plan maintained series 7.4.1 point 7.3.12

  prepare
  assert_failed_without_patch 7.4.1
}

@test "CI-T394 a failed point release after a blocked series yields no patch" {
  prep_repo 7.3.11
  series_release 7.4.1 CONFIG_FIXTURE_EXISTING_B
  write_plan maintained series 7.4.1 point 7.3.12

  prepare
  assert_failed_without_patch 7.3.12
  # the series was tried first, so it had left its work behind
  command grep -q '^curl .*linux-7\.4\.1\.tar' "$STUB_LOG"
}

@test "CI-T394 an output directory that is not empty is refused and left unchanged" {
  prep_repo 7.3.11
  point_release 7.3.12
  write_plan maintained point 7.3.12

  local entry before
  for entry in update.patch version unrelated .hidden; do
    echo "existing entry: $entry"
    rm -rf "${OUT:?}"
    mkdir "$OUT"
    echo stale >"$OUT/$entry"
    before=$(tree_checksum "$OUT")

    prepare
    [[ "$status" -eq 1 ]]
    [[ -n "$stderr" ]]
    [[ "$(tree_checksum "$OUT")" == "$before" ]]
  done

  # control: the same plan with an empty directory succeeds
  rm -rf "${OUT:?}"
  mkdir "$OUT"
  prepare
  assert_patch 7.3.12
}

# assert_checkout_kept STATUS: one run of the current plan ends with STATUS and
# leaves HEAD, refs, index, git configuration and files as they were.
assert_checkout_kept() {
  local before
  before=$(kp_state)
  rm -rf "${OUT:?}"
  prepare
  [[ "$status" -eq "$1" ]]
  [[ "$(kp_state)" == "$before" ]]
}

@test "CI-T395 the checkout is unchanged whatever the outcome, and its changes stay out of the patch" {
  prep_repo 7.3.11
  point_release 7.3.12
  series_release 7.4.1 CONFIG_FIXTURE_EXISTING_B
  series_release 7.5.1
  # work in progress of the caller
  echo 'echo staged' >"$UL_REPO/staged.sh"
  kp_git "$UL_REPO" add staged.sh
  echo ';; unstaged' >>"$UL_SCM"
  echo untracked >"$UL_REPO/untracked"

  # point release
  write_plan maintained point 7.3.12
  assert_checkout_kept 0
  assert_patch 7.3.12

  # blocked series, then point release
  write_plan maintained series 7.4.1 point 7.3.12
  assert_checkout_kept 0
  assert_patch 7.3.12

  # blocked series alone
  write_plan ended series 7.4.1
  assert_checkout_kept 3

  # series taken
  write_plan maintained series 7.5.1
  assert_checkout_kept 0
  assert_patch 7.5.1 "$UL_PKG_DIR/aux-files/p14s-gen1-amd.defconfig"

  # failed download
  write_plan maintained point 7.3.13
  assert_checkout_kept 1
}
