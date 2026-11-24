#!/usr/bin/env bats
# Static properties of the channel layout (no guix needed).

setup() {
  load ../helpers/common
  common_setup
}

teardown() {
  common_teardown
}

@test ".guix-channel declares version 0 and directory channel, nothing else" {
  [ -f "$REPO_ROOT/.guix-channel" ]
  local flat
  flat=$(command grep -v '^[[:space:]]*;' "$REPO_ROOT/.guix-channel" | tr -s ' \t\n' '   ' | sed -e 's/^ //' -e 's/ $//' -e 's/( /(/g' -e 's/ )/)/g')
  [ "$flat" = '(channel (version 0) (directory "channel"))' ]
}

@test ".guix-channel declares no channel dependencies" {
  [ -f "$REPO_ROOT/.guix-channel" ]
  run command grep -q 'dependencies' "$REPO_ROOT/.guix-channel"
  [ "$status" -ne 0 ]
}

@test "no Scheme file under channel/ refers to nonguix or nongnu modules" {
  [ -d "$REPO_ROOT/channel" ]
  [ -n "$(find "$REPO_ROOT/channel" -name '*.scm')" ]
  local hits
  hits=$(find "$REPO_ROOT/channel" -name '*.scm' -exec grep -E -n '\((nongnu|nonguix)' {} +) || true
  [ -z "$hits" ]
}

@test "channel/ holds no openspec, scripts, tests, keys or manifest files" {
  [ -d "$REPO_ROOT/channel" ]
  run find "$REPO_ROOT/channel" -mindepth 1 \
    \( -name openspec -o -name scripts -o -name tests -o -name keys -o -name 'manifest*.scm' \)
  [ -z "$output" ]
}

@test "channel/ contains the linux package module" {
  [ -f "$REPO_ROOT/channel/thinkpad-p14s-gen1-amd/packages/linux.scm" ]
}
