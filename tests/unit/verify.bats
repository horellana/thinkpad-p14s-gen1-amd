#!/usr/bin/env bats
# scripts/verify.sh against stub stage executables (VERIFY_STAGES_DIR): the
# pipeline order, range selection, failure handling, timings and the kernel
# handoff. The real stages are covered by verify-stages.bats.

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  load ../fixtures/verify/lib
  common_setup
  use_stubs
  vf_make_stages
}

teardown() {
  common_teardown
}

ALL="unit integration slow build post-build system-build vm-a vm-b"

@test "T114 runs all stages in order and exits 0 when every stage passes" {
  vf_run
  [[ "$status" -eq 0 ]]
  [[ "$(vf_ran)" == "$ALL" ]]
  local s prev=-1 pos
  for s in $ALL; do
    command grep -qE "^$s: pass \([0-9]+s\)" <<<"$output"
    pos=$(command grep -n "^==> $s\$" <<<"$output" | head -1 | cut -d: -f1)
    [[ -n "$pos" && "$pos" -gt "$prev" ]]
    prev=$pos
  done
}

@test "T115 a failing unit stage stops the pipeline and names the stage" {
  echo 1 >"$VF_STAGES_DIR/unit.fail"
  vf_run
  [[ "$status" -eq 1 ]]
  [[ "$(vf_ran)" == "unit" ]]
  [[ "${lines[*]}" != *"unit: pass"* ]]
  [[ "${stderr_lines[-1]}" == "verify: FAILED at stage unit" ]]
}

@test "T115 a failing post-build stage runs the earlier stages and none after it" {
  echo 3 >"$VF_STAGES_DIR/post-build.fail"
  vf_run
  [[ "$status" -eq 1 ]]
  [[ "$(vf_ran)" == "unit integration slow build post-build" ]]
  [[ "${stderr_lines[-1]}" == "verify: FAILED at stage post-build" ]]
}

@test "T115 a failing vm-b stage, the last one, still fails the pipeline" {
  echo 1 >"$VF_STAGES_DIR/vm-b.fail"
  vf_run
  [[ "$status" -eq 1 ]]
  [[ "$(vf_ran)" == "$ALL" ]]
  [[ "${stderr_lines[-1]}" == "verify: FAILED at stage vm-b" ]]
}

@test "T116 --from build runs build and everything after it" {
  vf_run --from build
  [[ "$status" -eq 0 ]]
  [[ "$(vf_ran)" == "build post-build system-build vm-a vm-b" ]]
}

@test "T116 --to slow runs only the stages up to slow" {
  vf_run --to slow
  [[ "$status" -eq 0 ]]
  [[ "$(vf_ran)" == "unit integration slow" ]]
}

@test "T116 --from post-build --to system-build runs exactly that range" {
  export VERIFY_KERNEL_OUT=/gnu/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-preset
  vf_run --from post-build --to system-build
  [[ "$status" -eq 0 ]]
  [[ "$(vf_ran)" == "post-build system-build" ]]
}

@test "T116 --from X --to X runs a single stage" {
  vf_run --from slow --to slow
  [[ "$status" -eq 0 ]]
  [[ "$(vf_ran)" == "slow" ]]
}

@test "T117 an unknown stage is a usage error listing the stage names" {
  vf_run --from nonsense
  [[ "$status" -eq 2 ]]
  local s all="$output"$'\n'"$stderr"
  for s in $ALL; do [[ "$all" == *"$s"* ]]; done
  [[ -z "$(cat "$VERIFY_ORDER_LOG")" ]]
}

@test "T117 an unknown option is a usage error listing the stage names" {
  vf_run --frobnicate
  [[ "$status" -eq 2 ]]
  local s all="$output"$'\n'"$stderr"
  for s in $ALL; do [[ "$all" == *"$s"* ]]; done
  [[ -z "$(cat "$VERIFY_ORDER_LOG")" ]]
}

@test "T117 an option without a value is a usage error listing the stage names" {
  vf_run --to
  [[ "$status" -eq 2 ]]
  local s all="$output"$'\n'"$stderr"
  for s in $ALL; do [[ "$all" == *"$s"* ]]; done
  [[ -z "$(cat "$VERIFY_ORDER_LOG")" ]]
}

@test "T117 an inverted range is a usage error listing the stage names" {
  vf_run --from vm-a --to unit
  [[ "$status" -eq 2 ]]
  local s all="$output"$'\n'"$stderr"
  for s in $ALL; do [[ "$all" == *"$s"* ]]; done
  [[ -z "$(cat "$VERIFY_ORDER_LOG")" ]]
}

@test "T118 writes a timestamped TSV with a header and one row per stage that ran" {
  echo 1 >"$VF_STAGES_DIR/slow.sleep"
  vf_run --to slow
  [[ "$status" -eq 0 ]]
  local tsv
  tsv=$(vf_tsv)
  [[ "$(basename "$tsv")" =~ ^verify-[0-9]{8}T[0-9]{6}Z\.tsv$ ]]
  [[ "$(head -1 "$tsv")" == $'stage\tstatus\tseconds\tstarted_utc' ]]
  [[ "$(wc -l <"$tsv")" -eq 4 ]]
  local s n=2 row
  for s in unit integration slow; do
    row=$(sed -n "${n}p" "$tsv")
    IFS=$'\t' read -r c1 c2 c3 c4 extra <<<"$row"
    [[ "$c1" == "$s" && "$c2" == pass && "$c3" =~ ^[0-9]+$ ]]
    [[ "$c4" =~ ^[0-9]{4}-?[0-9]{2}-?[0-9]{2}T[0-9]{2}:?[0-9]{2}:?[0-9]{2}Z$ && -z "$extra" ]]
    n=$((n + 1))
  done
  # a stage that sleeps one second is recorded with at least one second
  [[ "$(awk -F'\t' '$1=="slow" {print $3}' "$tsv")" -ge 1 ]]
}

@test "T118 records a failing stage as a fail row and leaves unrun stages out" {
  echo 1 >"$VF_STAGES_DIR/post-build.fail"
  vf_run
  [[ "$status" -eq 1 ]]
  local tsv
  tsv=$(vf_tsv)
  [[ "$(wc -l <"$tsv")" -eq 6 ]]
  [[ "$(awk -F'\t' '$1=="post-build" {print $2}' "$tsv")" =~ ^[Ff][Aa][Ii][Ll] ]]
  [[ "$(awk -F'\t' '$1=="build" {print $2}' "$tsv")" == pass ]]
  ! command grep -qE '^(system-build|vm-a|vm-b)	' "$tsv"
}

@test "T118 appends each row as its stage ends, before the next stage starts" {
  : >"$VF_STAGES_DIR/slow.snap"
  vf_run --to slow
  [[ "$status" -eq 0 ]]
  # what the slow stage saw while running: header plus unit and integration rows
  [[ "$(cut -f1 "$VF_STAGES_DIR/slow.snap" | tr '\n' ' ')" == "stage unit integration " ]]
}

@test "T119 without VERIFY_RESULTS_DIR the timings go to docs/results of the repo" {
  local repo="$TEST_ROOT/repo"
  copy_repo_tree "$repo" scripts docs/results
  local before copy_before new
  before=$(find "$REPO_ROOT/docs/results" -name 'verify-*.tsv' | wc -l)
  # the copy may already hold timings (an outer verify.sh run, committed results)
  copy_before=$(find "$repo/docs/results" -name 'verify-*.tsv' | sort)
  unset VERIFY_RESULTS_DIR
  VF_REPO="$repo"
  vf_run --to unit
  [[ "$status" -eq 0 ]]
  new=$(comm -13 <(printf '%s\n' "$copy_before") \
    <(find "$repo/docs/results" -name 'verify-*.tsv' | sort))
  [[ -n "$new" && "$(printf '%s\n' "$new" | wc -l)" -eq 1 && -f "$new" ]]
  [[ "$(head -1 "$new")" == $'stage\tstatus\tseconds\tstarted_utc' ]]
  [[ "$(find "$REPO_ROOT/docs/results" -name 'verify-*.tsv' | wc -l)" -eq "$before" ]]
}

@test "T120 the last stdout line of the build stage reaches later stages as VERIFY_KERNEL_OUT" {
  printf 'compiling...\n/gnu/store/cccccccccccccccccccccccccccccccc-linux-built\n' >"$VF_STAGES_DIR/build.out"
  export VERIFY_KERNEL_OUT=/gnu/store/dddddddddddddddddddddddddddddddd-stale-preset
  vf_run
  [[ "$status" -eq 0 ]]
  local s
  for s in post-build system-build vm-a vm-b; do
    [[ "$(vf_kernel_out "$s")" == /gnu/store/cccccccccccccccccccccccccccccccc-linux-built ]]
  done
}

@test "T121 starting after build with an unbuilt kernel fails without building" {
  export GUIX_STUB_DRY_RUN_STDERR=$'The following derivation would be built:\n   /gnu/store/eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee-linux-stub.drv'
  vf_run --from post-build
  [[ "$status" -eq 1 ]]
  [[ "$stderr" == *"verify: kernel is not built; run the build stage"* ]]
  [[ -z "$(cat "$VERIFY_ORDER_LOG")" ]]
  # every guix build call was a dry run
  local line
  while read -r line; do
    [[ "$line" == *" --dry-run"* || "$line" == *" -n "* || "$line" == *" -n" ]]
  done < <(command grep '^guix build' "$STUB_LOG")
  command grep -q '^guix build' "$STUB_LOG"
}

@test "T122 a dry run that needs no build resolves the kernel path for the later stages" {
  export GUIX_STUB_BUILD_OUT=/gnu/store/ffffffffffffffffffffffffffffffff-linux-resolved
  unset GUIX_STUB_DRY_RUN_STDERR
  vf_run --from post-build --to system-build
  [[ "$status" -eq 0 ]]
  [[ "$(vf_ran)" == "post-build system-build" ]]
  [[ "$(vf_kernel_out post-build)" == /gnu/store/ffffffffffffffffffffffffffffffff-linux-resolved ]]
  [[ "$(vf_kernel_out system-build)" == /gnu/store/ffffffffffffffffffffffffffffffff-linux-resolved ]]
}

@test "T122 a preset VERIFY_KERNEL_OUT is used without calling guix" {
  export VERIFY_KERNEL_OUT=/gnu/store/99999999999999999999999999999999-preset
  vf_run --from post-build --to system-build
  [[ "$status" -eq 0 ]]
  [[ "$(vf_kernel_out post-build)" == /gnu/store/99999999999999999999999999999999-preset ]]
  ! command grep -q '^guix' "$STUB_LOG"
}

@test "T123 the output of every stage stays visible" {
  vf_run --to integration
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"stub-stdout unit"* && "$output" == *"stub-stdout integration"* ]]
  [[ "$stderr" == *"stub-stderr unit"* && "$stderr" == *"stub-stderr integration"* ]]
}

@test "T123 the build stage output, including the store path line, stays visible" {
  vf_run --from build --to build
  [[ "$status" -eq 0 ]]
  [[ "$output" == *"stub-stdout build"* ]]
  [[ "$output" == *"/gnu/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-linux-stub-out"* ]]
}
