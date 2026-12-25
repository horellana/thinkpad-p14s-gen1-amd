#!/usr/bin/env bats
# scripts/check-kernel-update.sh PATCH VERSION: the bot signs what passes here,
# and the channel runs as root, so only the allowed change may pass.  Every
# refusal is paired with a correct patch that passes.
# Fixtures: tests/fixtures/kernel-update/patches.

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  load ../fixtures/kernel-update/patches/lib
  common_setup
  kp_make_repo 7.3.11
}

teardown() {
  common_teardown
}

# check PATCH_NAME VERSION: run the check; the repository must not change.
check() {
  local before
  before=$(kp_state)
  cd "$KP_REPO" || return 1
  run --separate-stderr timeout 60 "$KP_REPO/scripts/check-kernel-update.sh" \
    "$TEST_ROOT/$1.patch" "$2" </dev/null
  cd "$TEST_ROOT" || return 1
  echo "patch=$1 version=$2 status=$status"
  echo "stdout: $output"
  echo "stderr: $stderr"
  [[ "$(kp_state)" == "$before" ]]
}

assert_passes() { # PATCH_NAME VERSION TREE
  check "$1" "$2"
  [[ "$status" -eq 0 ]]
  [[ "$output" == "tree $3" ]]
}

assert_refused() { # PATCH_NAME VERSION
  check "$1" "$2"
  [[ "$status" -eq 1 ]]
  [[ -z "$output" ]]
  [[ -n "$stderr" ]]
}

# control VERSION: the correct update to VERSION passes.
control() {
  kp_valid control "$1"
  assert_passes control "$1" "$KP_TREE"
}

# ---- what passes ----------------------------------------------------------

@test "CI-T361 a point release passes and the printed tree is the patch applied to HEAD" {
  kp_valid point 7.3.12
  [[ "$KP_TREE" =~ ^[0-9a-f]{40}$ ]]
  [[ "$KP_TREE" != "$(git -C "$KP_REPO" rev-parse 'HEAD^{tree}')" ]]

  assert_passes point 7.3.12 "$KP_TREE"
}

@test "CI-T361 a point release is newer by number, so 7.3.10 follows 7.3.9" {
  kp_make_repo 7.3.9
  kp_valid point 7.3.10

  assert_passes point 7.3.10 "$KP_TREE"
}

@test "CI-T362 a series change passes without a defconfig change" {
  local version
  for version in 7.4 7.4.1 8.0; do
    kp_valid series "$version"
    assert_passes series "$version" "$KP_TREE"
  done
}

@test "CI-T362 a series change passes with a defconfig change" {
  local version
  for version in 7.4 7.4.1 8.0; do
    kp_begin
    kp_bump "$version"
    kp_change_defconfig
    kp_end series
    assert_passes series "$version" "$KP_TREE"
  done
}

# ---- extra files ----------------------------------------------------------

# refuses_extra PATH: a correct update that also writes PATH is refused.
refuses_extra() {
  kp_begin
  kp_bump 7.3.12
  mkdir -p "$KP_SCRATCH/$(dirname "$1")"
  printf 'echo extra\n' >>"$KP_SCRATCH/$1"
  kp_end extra
  assert_refused extra 7.3.12
  [[ "$stderr" == *"$1"* ]]
}

@test "CI-T363 an update that also touches a workflow is refused and names it" {
  control 7.3.12
  refuses_extra .github/workflows/ci.yml
  refuses_extra .github/workflows/new.yml
}

@test "CI-T363 an update that also touches the authorizations or the channel file is refused" {
  control 7.3.12
  refuses_extra .guix-authorizations
  refuses_extra .guix-channel
}

@test "CI-T363 an update that also touches a script or a list is refused" {
  control 7.3.12
  refuses_extra scripts/update-linux.sh
  refuses_extra scripts/check-kernel-update.sh
  refuses_extra ci/skipped-kernel-versions.txt
  refuses_extra "$KP_PKG/aux-files/required-options.txt"
}

@test "CI-T363 an update that adds a second signature is refused and names it" {
  control 7.3.12
  refuses_extra keys/signatures/linux-7.3.13.tar.sign
  refuses_extra keys/signatures/linux-7.3.12.tar.sign.scm
}

@test "CI-T363 an update that adds a new module or file is refused and names it" {
  control 7.3.12
  refuses_extra "$KP_PKG/extra.scm"
  refuses_extra channel/extra.scm
  refuses_extra extra-file
}

@test "CI-T363 an extra file is refused in a series change too" {
  control 7.4
  kp_begin
  kp_bump 7.4
  kp_change_defconfig
  echo ';; extra' >"$KP_SCRATCH/$KP_PKG/extra.scm"
  kp_end extra
  assert_refused extra 7.4
  [[ "$stderr" == *"$KP_PKG/extra.scm"* ]]
}

# ---- other changes in linux.scm -------------------------------------------

# refuses_scm SED_ARGS...: a correct update whose linux.scm is then edited with
# sed is refused.
refuses_scm() {
  kp_begin
  kp_bump 7.3.12
  cp "$KP_SCRATCH/$KP_SCM" "$TEST_ROOT/scm.bumped"
  sed -i "$@" "$KP_SCRATCH/$KP_SCM"
  # the edit must really have changed the file
  if cmp -s "$TEST_ROOT/scm.bumped" "$KP_SCRATCH/$KP_SCM"; then
    echo "sed $* changed nothing"
    return 1
  fi
  kp_end scm
  echo "linux.scm edit: $*"
  assert_refused scm 7.3.12
}

@test "CI-T364 a changed third line in linux.scm is refused" {
  control 7.3.12
  refuses_scm 's/cdn\.kernel\.org/kernel.example.invalid/'
  refuses_scm 's/(method url-fetch)/(method (begin (system* "id") url-fetch))/'
  refuses_scm 's/^;;; Fixture kernel package\./;;; Another comment./'
}

@test "CI-T364 code after the version or the hash on its line is refused" {
  control 7.3.12
  refuses_scm '/^(define %linux-version /s/$/ (system* "id")/'
  refuses_scm '/^(define %linux-hash /s/$/ (system* "id")/'
  refuses_scm '/^(define %linux-hash /s/$/ ; a comment/'
  refuses_scm 's/^(define %linux-version .*/(define %linux-version "7.3.12") (system* "id") ;")/'
  refuses_scm 's/^(define %linux-version .*/(define %linux-version (begin (system* "id") "7.3.12"))/'
}

# shellcheck disable=SC2016 # sed scripts, not shell expansions
@test "CI-T364 a second definition of the version or the hash is refused" {
  control 7.3.12
  refuses_scm '$a (define %linux-version "7.3.12")'
  refuses_scm '$a (define %linux-hash "1111111111111111111111111111111111111111111111111111")'
  refuses_scm '/^(define %linux-hash /p'
}

@test "CI-T364 carriage returns in linux.scm are refused" {
  control 7.3.12
  refuses_scm 's/$/\r/'
  refuses_scm '/^(define %linux-version /s/$/\r/'
  refuses_scm '/^(define %linux-hash /s/$/\r/'
}

# shellcheck disable=SC2016,SC1003 # sed scripts, not shell expansions
@test "CI-T364 removed, added, blank or moved lines in linux.scm are refused" {
  control 7.3.12
  refuses_scm '/^;;; values below/d'
  refuses_scm '$a \\'
  refuses_scm '1i ;; added'
  # the version line moved to the end of the file
  refuses_scm -e '/^(define %linux-version /{h;d}' -e '${p;x}'
}

@test "CI-T364 a linux.scm that loses its final newline is refused" {
  control 7.3.12
  kp_begin
  kp_bump 7.3.12
  truncate -s -1 "$KP_SCRATCH/$KP_SCM"
  kp_end newline
  assert_refused newline 7.3.12
}

# ---- modes, links, renames, deletions -------------------------------------

# refuses_tree VERSION COMMAND...: a correct update on which COMMAND then acts
# (in the scratch clone, after staging) is refused.
refuses_tree() {
  local version=$1
  shift
  kp_begin
  kp_bump "$version"
  kp_stage
  (cd "${KP_SCRATCH:?}" && "$@")
  kp_emit tree
  echo "after the update: $*"
  assert_refused tree "$version"
}

exec_bit() { # PATH
  git update-index --chmod=+x "$1"
}

as_symlink() { # PATH TARGET
  ln -sfn "$2" "$1"
  git add "$1"
}

as_gitlink() { # PATH
  git update-index --add --replace --cacheinfo "160000,$(git rev-parse HEAD),$1"
}

@test "CI-T365 an executable bit on an allowed path is refused" {
  control 7.3.12
  refuses_tree 7.3.12 exec_bit "$KP_SCM"
  refuses_tree 7.3.12 exec_bit keys/signatures/linux-7.3.12.tar.sign
  refuses_tree 7.4 exec_bit "$KP_DEFCONFIG"
}

@test "CI-T365 a symlink on an allowed path is refused" {
  control 7.3.12
  refuses_tree 7.3.12 as_symlink keys/signatures/linux-7.3.12.tar.sign /etc/passwd
  refuses_tree 7.3.12 as_symlink "$KP_SCM" /etc/passwd
  refuses_tree 7.4 as_symlink "$KP_DEFCONFIG" /etc/passwd
}

@test "CI-T365 a gitlink is refused" {
  control 7.3.12
  refuses_tree 7.3.12 as_gitlink keys/signatures/linux-7.3.12.tar.sign
  refuses_tree 7.3.12 as_gitlink channel/submodule
}

@test "CI-T365 a rename is refused" {
  control 7.3.12
  refuses_tree 7.3.12 git mv keys/signatures/linux-7.3.11.tar.sign keys/signatures/linux-7.3.10.tar.sign
  refuses_tree 7.3.12 git mv "$KP_SCM" "$KP_PKG/linux2.scm"
  refuses_tree 7.4 git mv "$KP_DEFCONFIG" "$KP_PKG/aux-files/other.defconfig"

  # the new signature presented as a rename of the previous one
  kp_begin
  kp_bump 7.3.12
  mv "$KP_SCRATCH/keys/signatures/linux-7.3.11.tar.sign" \
    "$KP_SCRATCH/keys/signatures/linux-7.3.12.tar.sign"
  kp_end rename
  command grep -q '^rename from keys/signatures/linux-7.3.11.tar.sign$' "$TEST_ROOT/rename.patch"
  assert_refused rename 7.3.12
}

@test "CI-T365 a deletion is refused" {
  control 7.3.12
  refuses_tree 7.3.12 git rm -q keys/signatures/linux-7.3.11.tar.sign
  refuses_tree 7.3.12 git rm -qf "$KP_SCM"
  refuses_tree 7.4 git rm -q "$KP_DEFCONFIG"
}

# ---- hostile paths --------------------------------------------------------

# refuses_stanza OLD_HEADER_PATH NEW_HEADER_PATH: a correct patch followed by a
# hand-written new file under these names is refused.
refuses_stanza() {
  kp_valid hostile 7.3.12
  printf 'diff --git %s %s\nnew file mode 100644\n--- /dev/null\n+++ %s\n@@ -0,0 +1 @@\n+#!/bin/sh\n' \
    "$1" "$2" "$2" >>"$TEST_ROOT/hostile.patch"
  echo "added path: $2"
  assert_refused hostile 7.3.12
}

assert_nothing_escaped() {
  local hook="$KP_REPO/.git/hooks/pre-commit"
  [[ -z "$(find "$TEST_ROOT" -name '*escaped*')" ]]
  [[ ! -e "$hook" ]]
}

@test "CI-T366 paths that climb out of the repository are refused and nothing is written" {
  control 7.3.12
  refuses_stanza a/../escaped b/../escaped
  refuses_stanza a/keys/signatures/../../../escaped b/keys/signatures/../../../escaped
  assert_nothing_escaped
}

@test "CI-T366 paths inside .git are refused and nothing is written" {
  control 7.3.12
  refuses_stanza a/.git/hooks/pre-commit b/.git/hooks/pre-commit
  refuses_stanza a/.git/escaped b/.git/escaped
  refuses_stanza a/channel/.git/escaped b/channel/.git/escaped
  assert_nothing_escaped
}

@test "CI-T366 absolute paths are refused and nothing is written" {
  control 7.3.12
  refuses_stanza "a/$TEST_ROOT/escaped-1" "b/$TEST_ROOT/escaped-1"
  assert_nothing_escaped
  refuses_stanza "$TEST_ROOT/escaped-2" "$TEST_ROOT/escaped-2"
  assert_nothing_escaped
}

@test "CI-T366 quoted and non-ASCII paths are refused" {
  control 7.3.12
  local path
  for path in $'channel/\303\251xtra.scm' \
    $'keys/signatures/linux-7.3.12.tar.sign\n' \
    $'keys/signatures/linux-7.3.12.tar.sign\t' \
    'keys/signatures/linux-7.3.12.tar.sign"x' \
    $'channel/thinkpad-p14s-gen1-amd/packages/linux.scm\nx'; do
    kp_begin
    kp_bump 7.3.12
    echo 'x' >"$KP_SCRATCH/$path"
    kp_end quoted
    command grep -q '^diff --git "' "$TEST_ROOT/quoted.patch"
    assert_refused quoted 7.3.12
  done
}

# ---- version, hash and signature ------------------------------------------

@test "CI-T367 a patch for another version than the argument is refused" {
  control 7.3.12
  assert_refused control 7.3.13
  assert_refused control 7.4
}

@test "CI-T367 a version that is not newer than the packaged one is refused" {
  control 7.3.12
  local version
  # 7.3.9 and 7.3.2 sort after 7.3.11 as text
  for version in 7.3.10 7.3.9 7.3.2 7.3 7.2.99 6.99; do
    kp_valid older "$version"
    assert_refused older "$version"
  done
  # same version, new hash
  kp_begin
  sed -i "s/$KP_OLD_HASH/$KP_NEW_HASH/" "$KP_SCRATCH/$KP_SCM"
  kp_end same
  assert_refused same 7.3.11
}

@test "CI-T367 an invalid version is refused even when the patch carries it" {
  control 7.3.12
  local version
  for version in 7.4.0 07.4 7.04 7.4-rc1 7.4.1.1 7.99999 7; do
    kp_valid invalid "$version"
    check invalid "$version"
    [[ "$status" -eq 1 || "$status" -eq 2 ]]
    [[ -z "$output" ]]
  done
  # an argument that would match the patch's version as a pattern
  for version in '7.3.1.' '7.3.[0-9]*' '.*' $'7.3.12\n' ''; do
    check control "$version"
    [[ "$status" -eq 1 || "$status" -eq 2 ]]
    [[ -z "$output" ]]
  done
}

@test "CI-T367 a malformed hash is refused" {
  control 7.3.12
  local hash
  for hash in "" "${KP_NEW_HASH:1}" "${KP_NEW_HASH}1" "e${KP_NEW_HASH:1}" \
    "u${KP_NEW_HASH:1}" "M${KP_NEW_HASH:1}" "-${KP_NEW_HASH:1}"; do
    kp_begin
    kp_bump 7.3.12 "$hash"
    kp_end hash
    echo "hash: '$hash'"
    assert_refused hash 7.3.12
  done
}

@test "CI-T367 an unchanged hash is refused" {
  control 7.3.12
  kp_begin
  kp_bump 7.3.12 "$KP_OLD_HASH"
  kp_end hash
  assert_refused hash 7.3.12
}

@test "CI-T367 a signature of another version, or none, is refused" {
  control 7.3.12
  kp_begin
  kp_bump 7.3.12
  mv "$KP_SCRATCH/keys/signatures/linux-7.3.12.tar.sign" \
    "$KP_SCRATCH/keys/signatures/linux-7.3.13.tar.sign"
  kp_end other
  assert_refused other 7.3.12

  kp_begin
  kp_bump 7.3.12
  mv "$KP_SCRATCH/keys/signatures/linux-7.3.12.tar.sign" "$TEST_ROOT/unused.sign"
  kp_end none
  assert_refused none 7.3.12
}

@test "CI-T367 a changed old signature is refused" {
  control 7.3.12
  local old
  for old in 7.3.6 7.3.11; do
    kp_begin
    kp_bump 7.3.12
    kp_signature other >"$KP_SCRATCH/keys/signatures/linux-$old.tar.sign"
    kp_end old
    assert_refused old 7.3.12
  done
}

# ---- defconfig ------------------------------------------------------------

@test "CI-T368 a defconfig change in a point release is refused" {
  control 7.3.12
  kp_begin
  kp_bump 7.3.12
  kp_change_defconfig
  kp_end defconfig
  assert_refused defconfig 7.3.12

  kp_begin
  kp_bump 7.3.12
  sed -i '/^CONFIG_VME_BUS=/d' "$KP_SCRATCH/$KP_DEFCONFIG"
  kp_end defconfig
  assert_refused defconfig 7.3.12

  # from 7.4, 7.4.1 is a point release too
  kp_make_repo 7.4
  control 7.4.1
  kp_begin
  kp_bump 7.4.1
  kp_change_defconfig
  kp_end defconfig
  assert_refused defconfig 7.4.1
}

@test "CI-T368 a series change whose defconfig has a line that is not a config line is refused" {
  control 7.4
  local line
  # shellcheck disable=SC2016 # literal text of a hostile line
  for line in '# a comment' '' '$(shell id)' 'source "/etc/passwd"' 'include x' \
    'CONFIG_A' 'config A' '(system* "id")'; do
    kp_begin
    kp_bump 7.4
    kp_change_defconfig
    printf '%s\n' "$line" >>"$KP_SCRATCH/$KP_DEFCONFIG"
    kp_end defconfig
    echo "defconfig line: '$line'"
    assert_refused defconfig 7.4
  done
}

# series_defconfig SED_OR_LINE...: patch "defconfig" of a correct update to 7.4
# whose defconfig is then edited by the given command.
series_defconfig() {
  kp_begin
  kp_bump 7.4
  "$@" "$KP_SCRATCH/$KP_DEFCONFIG"
  kp_end defconfig
}

add_line() { printf '%s\n' "$1" >>"$2"; } # LINE FILE

@test "CI-T368 a series change may remove lines, keep text values and set numbers" {
  # removed, as 7.4 removes an option that is now implied; a text value too
  series_defconfig sed -i -e '/^CONFIG_BLK_DEV_NVME=y$/d' -e '/^CONFIG_LSM=/d'
  assert_passes defconfig 7.4 "$KP_TREE"
  # an unchanged text value on another line of the file
  # shellcheck disable=SC2016 # a sed script, not a shell expansion
  series_defconfig sed -i -e '/^CONFIG_LOCALVERSION=/{h;d}' -e '${p;x}'
  assert_passes defconfig 7.4 "$KP_TREE"

  local line
  for line in CONFIG_NEW=y CONFIG_NEW=m CONFIG_NEW=0 CONFIG_NEW=131072 \
    CONFIG_NEW=0x0 CONFIG_NEW=0xffffffff81000000 CONFIG_NEW=0xC0DE \
    '# CONFIG_NEW is not set'; do
    series_defconfig add_line "$line"
    echo "added line: $line"
    assert_passes defconfig 7.4 "$KP_TREE"
  done
  # a changed number
  series_defconfig sed -i 's/^CONFIG_PHYSICAL_ALIGN=.*/CONFIG_PHYSICAL_ALIGN=0x200000/'
  assert_passes defconfig 7.4 "$KP_TREE"
}

@test "CI-T368 a text value that a series change adds or changes is refused" {
  control 7.4
  local line
  for line in 'CONFIG_CMDLINE="init=/bin/sh"' 'CONFIG_INITRAMFS_SOURCE="/tmp/x"' \
    'CONFIG_EXTRA_FIRMWARE="blob.bin"' 'CONFIG_NEW=""' 'CONFIG_NEW="y"' \
    'CONFIG_NEW="64"' 'CONFIG_CMDLINE="landlock,yama"' \
    'CONFIG_CMDLINE="x CONFIG_BLK_DEV_NVME=y"'; do
    series_defconfig add_line "$line"
    echo "added line: $line"
    assert_refused defconfig 7.4
  done
  series_defconfig sed -i 's/^CONFIG_LSM=.*/CONFIG_LSM="yama"/'
  assert_refused defconfig 7.4
  series_defconfig sed -i 's/^CONFIG_LOCALVERSION=.*/CONFIG_LOCALVERSION="-p14s -x"/'
  assert_refused defconfig 7.4
  # in the place of a number
  series_defconfig sed -i 's/^CONFIG_PHYSICAL_ALIGN=.*/CONFIG_PHYSICAL_ALIGN="0x1000000"/'
  assert_refused defconfig 7.4
}

@test "CI-T368 an added value that is not y, m or a number is refused" {
  control 7.4
  local value
  for value in '' n Y yes 'y ' ' y' 12abc 0x 0xZZ 1.5 text 'm # x' '64 65'; do
    series_defconfig add_line "CONFIG_NEW=$value"
    echo "added value: '$value'"
    assert_refused defconfig 7.4
  done
}

# ---- unusable patches -----------------------------------------------------

@test "CI-T369 an empty or missing patch is refused" {
  control 7.3.12
  : >"$TEST_ROOT/empty.patch"
  assert_refused empty 7.3.12
  check missing 7.3.12
  [[ "$status" -eq 1 ]]
  [[ -z "$output" ]]
}

@test "CI-T369 a truncated patch is refused" {
  control 7.3.12
  local line
  # cut inside the hunk of linux.scm, right after the new version line
  line=$(command grep -n '^+(define %linux-version ' "$TEST_ROOT/control.patch" | cut -d: -f1)
  head -n "$line" "$TEST_ROOT/control.patch" >"$TEST_ROOT/truncated.patch"
  assert_refused truncated 7.3.12
  # cut in the middle of a line
  head -c "$(($(stat -c %s "$TEST_ROOT/control.patch") - 20))" "$TEST_ROOT/control.patch" \
    >"$TEST_ROOT/truncated.patch"
  assert_refused truncated 7.3.12
}

@test "CI-T369 a patch that does not apply to HEAD is refused" {
  control 7.3.12
  local head_repo=$KP_REPO
  # shellcheck disable=SC2030 # KP_REPO is put back below
  # made against a tree that packages 7.3.10
  kp_make_repo 7.3.10
  kp_valid stale 7.3.12
  # shellcheck disable=SC2030
  KP_REPO=$head_repo
  assert_refused stale 7.3.12

  # the same patch applies to the working tree but not to HEAD
  kp_scm 7.3.10 "$KP_OLD_HASH" >"$KP_REPO/$KP_SCM"
  kp_signature 7.3.10 >"$KP_REPO/keys/signatures/linux-7.3.10.tar.sign"
  assert_refused stale 7.3.12
}

# shellcheck disable=SC2031 # KP_REPO is the one setup made
@test "CI-T369 uncommitted and staged changes are neither judged, included nor lost" {
  kp_valid point 7.3.12
  echo ';; staged' >>"$KP_REPO/$KP_SCM"
  echo 'echo staged' >"$KP_REPO/staged.sh"
  git -C "$KP_REPO" add -A
  echo ';; unstaged' >>"$KP_REPO/$KP_SCM"
  echo 'untracked' >"$KP_REPO/untracked"

  # check() compares the working tree, index and HEAD before and after
  assert_passes point 7.3.12 "$KP_TREE"
}
