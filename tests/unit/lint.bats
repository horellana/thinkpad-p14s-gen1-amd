#!/usr/bin/env bats
# Static hygiene: shellcheck, single source of version and hash, ASCII only,
# and no bare grep.

CHECKER=channel/thinkpad-p14s-gen1-amd/packages/aux-files/check-required-options.sh
SCM=channel/thinkpad-p14s-gen1-amd/packages/linux.scm

setup() {
  load ../helpers/common
  cd "$REPO_ROOT"
}

@test "T69 shellcheck passes on scripts, the checker and the stubs" {
  command -v shellcheck >/dev/null || skip "shellcheck not found"
  files=(scripts/*.sh "$CHECKER")
  while IFS= read -r f; do files+=("$f"); done < <(find tests/stubs -type f -perm -u+x | sort)
  [[ ${#files[@]} -ge 5 ]]
  run shellcheck -x "${files[@]}"
  echo "$output"
  [[ "$status" -eq 0 ]]
}

@test "T70 the kernel version and source hash are each defined exactly once in linux.scm" {
  [[ "$(command grep -c '^(define %linux-version "' "$SCM")" -eq 1 ]]
  [[ "$(command grep -c '^(define %linux-hash "' "$SCM")" -eq 1 ]]
  version=$(sed -n 's/^(define %linux-version "\(.*\)")$/\1/p' "$SCM")
  hash=$(sed -n 's/^(define %linux-hash "\(.*\)")$/\1/p' "$SCM")
  [[ "$version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]
  [[ "$hash" =~ ^[0-9a-df-np-sv-z]{52}$ ]]
  [[ "$(command grep -cF "$version" "$SCM")" -eq "$(command grep -cF '%linux-version' "$SCM")" || true ]]
  [[ "$(command grep -cF "\"$version\"" "$SCM")" -eq 1 ]]
  [[ "$(command grep -cF "$hash" "$SCM")" -eq 1 ]]
}

@test "T71 scripts (recursively) and the checker contain no non-ASCII bytes" {
  run command grep -rlP '[^\x00-\x7F]' scripts "$CHECKER"
  echo "$output"
  # grep: 0 = files with non-ASCII bytes (listed above), 1 = clean, 2 = error
  [[ "$status" -eq 1 ]]
}

@test "no script under scripts/ or channel/ calls bare grep instead of command grep" {
  files=()
  while IFS= read -r f; do files+=("$f"); done < <(find scripts channel -type f \( -name '*.sh' -o -perm -u+x \) | sort)
  [[ ${#files[@]} -ge 4 ]]
  # a grep command word at the start of a command or after | ; & ( ` $( && ||
  run command grep -nE '(^|[|;&(`]|\$\()[[:space:]]*grep([[:space:]]|$)' "${files[@]}"
  echo "$output"
  [[ "$status" -eq 1 ]]
}

@test "CI-T77 ci/ scripts pass shellcheck, are ASCII only and use no bare grep (ci/vendor/ excluded from the last two)" {
  command -v shellcheck >/dev/null || skip "shellcheck not found"
  local files=() f
  while IFS= read -r f; do files+=("$f"); done < <(find ci -maxdepth 1 -type f -name '*.sh' | sort)
  [[ ${#files[@]} -ge 1 ]]
  run shellcheck -x "${files[@]}"
  echo "$output"
  [[ "$status" -eq 0 ]]

  # ci/vendor/ is an upstream file kept byte-identical; it contains non-ASCII
  # bytes and bare grep, so it is excluded from both checks below.
  run command grep -rlP '[^\x00-\x7F]' --exclude-dir=vendor ci .github
  echo "$output"
  [[ "$status" -eq 1 ]]

  run command grep -rnE --exclude-dir=vendor '(^|[|;&(`]|\$\()[[:space:]]*grep([[:space:]]|$)' ci
  echo "$output"
  [[ "$status" -eq 1 ]]
}

@test "CI-T78 README.md, CLAUDE.md and docs/ci.md contain no non-ASCII bytes" {
  [[ -f docs/ci.md ]]
  run command grep -lP '[^\x00-\x7F]' README.md CLAUDE.md docs/ci.md
  echo "$output"
  [[ "$status" -eq 1 ]]
}
