#!/usr/bin/env bats
# T134: static hygiene for the VM/verify scripts: shellcheck, ASCII only
# (also covered recursively for scripts/ by lint.bats), and no bare grep.

setup() {
  load ../helpers/common
  cd "$REPO_ROOT"
}

@test "shellcheck passes on verify.sh, the stages, the vm scripts and the lib" {
  command -v shellcheck >/dev/null || skip "shellcheck not found"
  files=(scripts/verify.sh)
  while IFS= read -r f; do files+=("$f"); done < <(find scripts/stages scripts/lib -type f ! -name '*.scm' ! -name '*.html' | sort)
  while IFS= read -r f; do files+=("$f"); done < <(find scripts/vm -type f -name '*.sh' ! -name guest-checks.sh | sort)
  [[ ${#files[@]} -ge 10 ]]
  run shellcheck -x "${files[@]}"
  echo "$output"
  [[ "$status" -eq 0 ]]
}

@test "shellcheck passes on the guest files checked as POSIX sh" {
  command -v shellcheck >/dev/null || skip "shellcheck not found"
  [[ -f scripts/vm/guest-checks.sh && -f scripts/vm/init.in ]]
  run shellcheck -s sh scripts/vm/guest-checks.sh scripts/vm/init.in
  echo "$output"
  [[ "$status" -eq 0 ]]
}

@test "no vm, stage, lib or verify script calls bare grep instead of command grep" {
  files=(scripts/verify.sh)
  while IFS= read -r f; do files+=("$f"); done < <(find scripts/vm scripts/stages scripts/lib -type f | sort)
  [[ ${#files[@]} -ge 10 ]]
  run command grep -nE '(^|[|;&(`]|\$\()[[:space:]]*grep([[:space:]]|$)' "${files[@]}"
  echo "$output"
  [[ "$status" -eq 1 ]]
}
