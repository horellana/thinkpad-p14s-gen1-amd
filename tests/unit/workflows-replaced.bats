#!/usr/bin/env bats
# The daily release watch was replaced by the automatic kernel update: nothing
# of it may stay behind.

setup() {
  load ../helpers/common
  cd "$REPO_ROOT" || return 1
}

@test "CI-T400 nothing of the replaced release watch remains in .github, scripts and tests" {
  # not written out, so that this file does not find itself
  local old='kernel[-_ ]?'"watch"
  run command grep -rIilE "$old" .github scripts tests
  echo "$output"
  [[ "$status" -eq 1 ]]
  run find .github scripts tests -regextype posix-extended -iregex ".*$old.*"
  echo "$output"
  [[ -z "$output" ]]
}
