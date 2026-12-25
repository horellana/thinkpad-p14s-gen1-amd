#!/usr/bin/env bats
# scripts/export-kernel.sh OUTDIR [STORE-ITEM] writes the built kernel as
# OUTDIR/kernel.nar.zst and describes it in OUTDIR/kernel.json. It never builds,
# and on failure leaves neither file. Its Guix work on the item goes through
# scripts/lib/export-nar.scm, stubbed here.
# Fixtures: tests/fixtures/export-kernel/.

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  load ../fixtures/export-kernel/lib
  common_setup
  ek_setup
}

teardown() {
  common_teardown
}

@test "CI-T122 an export writes exactly the archive and a description of it" {
  ek_run "$EK_OUT" "$EK_ITEM"
  [[ "$status" -eq 0 ]]

  [[ "$(ek_files "$EK_OUT")" == $'kernel.json\nkernel.nar.zst' ]]
  local archive="$EK_OUT/kernel.nar.zst" json="$EK_OUT/kernel.json"
  [[ -f "$archive" && ! -L "$archive" && -f "$json" && ! -L "$json" ]]
  cmp "$STUB_ARCHIVE" "$archive"

  cat "$json"
  jq -e '
    ([.commit, .guix_commit, .store_path, .nar_hash, .archive_sha256] | all(type == "string"))
    and ([.nar_size, .archive_size] | all(type == "number" and . == floor))
    and (.references | type == "array")' "$json"

  local sum size
  sum=$(sha256sum "$archive")
  size=$(stat -c %s "$archive")
  [[ "$(jq -r .commit "$json")" == "$EK_COMMIT" ]]
  [[ "$(jq -r .guix_commit "$json")" == "$EK_GUIX_COMMIT" ]]
  [[ "$(jq -r .store_path "$json")" == "$EK_ITEM" ]]
  [[ "$(jq -r .archive_sha256 "$json")" == "${sum%% *}" ]]
  [[ "$(jq -r .archive_size "$json")" == "$size" ]]
  [[ "$(jq -r .nar_hash "$json")" == "$EK_NAR_HASH" ]]
  [[ "$(jq -r .nar_size "$json")" == "$EK_NAR_SIZE" ]]
  [[ "$(jq -c .references "$json")" == "$EK_REFERENCES" ]]
}

@test "CI-T122 an item without references is described with an empty list, into an existing empty OUTDIR" {
  ek_meta '[]'
  mkdir "$EK_OUT"
  ek_run "$EK_OUT" "$EK_ITEM"
  [[ "$status" -eq 0 ]]
  [[ "$(ek_files "$EK_OUT")" == $'kernel.json\nkernel.nar.zst' ]]
  [[ "$(jq -c .references "$EK_OUT/kernel.json")" == '[]' ]]
}

@test "CI-T123 without STORE-ITEM the built kernel is found by a dry run, and nothing is built" {
  ek_run "$EK_OUT"
  [[ "$status" -eq 0 ]]
  [[ "$(jq -r .store_path "$EK_OUT/kernel.json")" == "$EK_ITEM" ]]

  local builds
  builds=$(command grep -E '^guix build( |$)' "$STUB_LOG")
  echo "$builds"
  [[ "$builds" == *"linux-thinkpad-p14s-gen1-amd"* ]]
  [[ "$builds" =~ (-L ?|--load-path[= ])"$EK_REPO/channel"( |$) ]]
  run command grep -Ev -- ' (--dry-run|-n)( |$)' <<<"$builds"
  [[ "$status" -eq 1 ]]
}

@test "CI-T124 a kernel that would have to be built is refused" {
  export STUB_DRY=would-build
  ek_run "$EK_OUT"
  ek_logged '^guix build .*(--dry-run|-n)'
  ek_assert_failed
  shopt -s nocasematch
  [[ "$stderr" =~ not\ (been\ )?built ]]
  if ek_logged '^guix repl '; then
    echo "the helper was called" >&2
    return 1
  fi
}

@test "CI-T124 a kernel whose store path does not exist is refused" {
  export STUB_DRY_PATH=/gnu/store/00000000000000000000000000000000-linux-thinkpad-p14s-gen1-amd-0.0.0
  [[ ! -e "$STUB_DRY_PATH" ]]
  ek_run "$EK_OUT"
  ek_logged '^guix build .*(--dry-run|-n)'
  ek_assert_failed
  shopt -s nocasematch
  [[ "$stderr" =~ not\ (been\ )?built ]]
  if ek_logged '^guix repl '; then
    echo "the helper was called" >&2
    return 1
  fi
}

# helper_failure MODE: with the helper misbehaving, the export fails and leaves
# neither file.
helper_failure() {
  export STUB_HELPER=$1
  ek_run "$EK_OUT" "$EK_ITEM"
  ek_logged '^guix repl '
  ek_assert_failed
}

@test "CI-T125 a helper failing after part of the archive leaves no files" {
  helper_failure fail-partial
}

@test "CI-T125 a helper failing after complete output leaves no files" {
  helper_failure fail-late
}

@test "CI-T126 empty metadata fails the export and leaves no files" {
  helper_failure empty-metadata
}

@test "CI-T126 metadata that is not JSON fails the export and leaves no files" {
  helper_failure not-json
}

@test "CI-T126 truncated JSON metadata fails the export and leaves no files" {
  helper_failure truncated-json
}

@test "CI-T126 an empty archive fails the export and leaves no files" {
  helper_failure empty-archive
}

@test "CI-T126 a missing archive fails the export and leaves no files" {
  helper_failure no-archive
}

@test "CI-T127 an unreadable repository commit fails the export and leaves no files" {
  rm -rf "$EK_REPO/.git"
  run git -C "$EK_REPO" rev-parse HEAD
  [[ "$status" -ne 0 ]]
  ek_run "$EK_OUT" "$EK_ITEM"
  ek_assert_failed
}

@test "CI-T127 a failing guix describe fails the export and leaves no files" {
  export STUB_DESCRIBE=fail
  ek_run "$EK_OUT" "$EK_ITEM"
  ek_logged '^guix describe '
  ek_assert_failed
}

@test "CI-T127 a guix describe without the guix channel fails the export and leaves no files" {
  export STUB_DESCRIBE=no-guix
  ek_run "$EK_OUT" "$EK_ITEM"
  ek_logged '^guix describe '
  ek_assert_failed
}

# refused_outdir: the export of EK_ITEM into EK_OUT is refused and EK_OUT stays
# as it was.
refused_outdir() {
  local before after
  before=$(find "$EK_OUT" -printf '%P %y %m %s\n' -type f -exec sha256sum {} + | sort)
  ek_run "$EK_OUT" "$EK_ITEM"
  ek_assert_refused
  after=$(find "$EK_OUT" -printf '%P %y %m %s\n' -type f -exec sha256sum {} + | sort)
  [[ "$after" == "$before" ]]
}

@test "CI-T128 a non-empty OUTDIR is refused and left as it was" {
  mkdir "$EK_OUT"
  echo mine >"$EK_OUT/kernel.json"
  echo mine >"$EK_OUT/other"
  refused_outdir
}

@test "CI-T128 an OUTDIR holding only a hidden file is refused and left as it was" {
  mkdir "$EK_OUT"
  echo mine >"$EK_OUT/.hidden"
  refused_outdir
}

@test "CI-T128 an OUTDIR that is a file is refused and left as it was" {
  echo mine >"$EK_OUT"
  refused_outdir
}

# usage_error ARG...: a usage error, before guix is called or OUTDIR made.
usage_error() {
  : >"$STUB_LOG"
  ek_run "$@" || return 1
  ek_assert_failed || return 1
  [[ "$stderr" == *[Uu]sage* ]] || return 1
  [[ ! -e "$EK_OUT" ]] || return 1
  [[ ! -s "$STUB_LOG" ]] || {
    echo "called: $(cat "$STUB_LOG")" >&2
    return 1
  }
}

@test "CI-T129 a wrong number of arguments is a usage error" {
  usage_error
  usage_error "$EK_OUT" "$EK_ITEM" extra
}

@test "CI-T129 a STORE-ITEM that is not a top-level store item is a usage error" {
  mkdir "$TEST_ROOT/not-in-store"
  [[ -d "$EK_ITEM/bin" ]]
  local item
  for item in relative/item "$TEST_ROOT/not-in-store" /gnu/store "$EK_ITEM/bin" \
    "/gnu/store/../..$TEST_ROOT/not-in-store" \
    /gnu/store/00000000000000000000000000000000-absent; do
    echo "STORE-ITEM: $item"
    usage_error "$EK_OUT" "$item"
  done
}
