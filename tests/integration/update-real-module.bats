#!/usr/bin/env bats
# T67: update-linux.sh --no-build on a temp copy of the REAL repo (real
# linux.scm, real channel), with the fixture mirror. Afterwards the real Guix
# must load the module and show the new version.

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
  common_setup
  ORIG_PATH=$PATH
  ul_setup
}

teardown() {
  common_teardown
}

@test "after update-linux --no-build on a copy of the real repo, guix show loads the module and reports the new version" {
  command -v guix >/dev/null || skip "system guix not found"
  copy_repo_tree "$UL_REPO"
  [[ -f "$UL_SCM" ]]
  current=$(ul_scm_version)
  # the first release of a series, 7.4, has no third number
  [[ "$current" =~ ^([0-9]+\.[0-9]+)(\.([0-9]+))?$ ]]
  new="${BASH_REMATCH[1]}.$((${BASH_REMATCH[3]:-0} + 1))"
  UL_SYMBOLS='CONFIG_DEFAULT_BAR=y' ul_make_release "$new"
  ul_write_releases "$new"

  ul_run --no-build
  echo "$UL_ALL"
  [[ "$status" -eq 0 ]]
  [[ "$(ul_scm_version)" == "$new" ]]
  [[ "$(ul_scm_hash)" == "$(ul_expected_hash "$new")" ]]

  # the real guix, not the stub
  run env PATH="$ORIG_PATH" guix show -L "$UL_REPO/channel" linux-thinkpad-p14s-gen1-amd
  echo "$output"
  [[ "$status" -eq 0 ]]
  shown=$(printf '%s\n' "$output" | sed -n 's/^version: //p' | head -n1)
  [[ "$shown" == "$new" ]]
}
