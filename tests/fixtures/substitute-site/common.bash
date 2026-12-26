# shellcheck shell=bash
# status and stderr come from bats "run".
# shellcheck disable=SC2034,SC2154
# Shared by the unit and integration tests of scripts/make-substitute-site.sh.
# Load after tests/helpers/common.

SS_FIXTURES="$REPO_ROOT/tests/fixtures/substitute-site"
SS_SCRIPT="$REPO_ROOT/scripts/make-substitute-site.sh"
SS_PACKAGE=linux-thinkpad-p14s-gen1-amd

# ss_store_path CHAR [NAME]: a made-up store path whose hash is CHAR 32 times.
ss_store_path() {
  local hash
  printf -v hash '%32s' ''
  printf '/gnu/store/%s-%s\n' "${hash// /$1}" "${2:-$SS_PACKAGE-7.3.6}"
}

# ss_hash CHAR: the hash part of ss_store_path CHAR.
ss_hash() {
  local path
  path=$(ss_store_path "$1")
  path=${path#/gnu/store/}
  printf '%s\n' "${path%%-*}"
}

# ss_pinned_guix: the Guix commit of ci/channels.lock.
ss_pinned_guix() {
  sed -nE 's/.*\(commit "([0-9a-f]{40})"\).*/\1/p' "$REPO_ROOT/ci/channels.lock"
}

# ss_field NARINFO NAME: the value of one narinfo field.
ss_field() { sed -n "s/^$2: //p" "$1"; }

# ss_index DIR: the hashes listed by DIR/kernels.json, on one line; fails on
# any other shape or schema.
ss_index() {
  jq -er 'if .schema == 1 and (keys == ["kernels", "schema"])
          then .kernels | join(" ") else error("unexpected index") end' \
    "$1/kernels.json"
}

# ss_assert_site DIR HASH...: DIR holds exactly the site that lists HASH...,
# newest first, and every archive is named after its content.
ss_assert_site() {
  local dir=$1 hash url sum expected got
  shift
  [[ "$(ss_index "$dir")" == "$*" ]] || {
    echo "index: $(cat "$dir/kernels.json"), expected: $*" >&2
    return 1
  }
  command grep -qx 'StoreDir: /gnu/store' "$dir/nix-cache-info" || return 1
  expected=$'d \nd nar\nf index.html\nf kernels.json\nf nix-cache-info'
  for hash in "$@"; do
    url=$(ss_field "$dir/$hash.narinfo" URL) || return 1
    sum=$(sha256sum "$dir/$url") || return 1
    [[ "$url" == "nar/${sum%% *}.nar.zst" ]] || {
      echo "$hash.narinfo: URL $url, content ${sum%% *}" >&2
      return 1
    }
    expected+=$'\n'"f $hash.narinfo"$'\n'"f $url"
  done
  got=$(find "$dir" -printf '%y %P\n' | sort)
  expected=$(sort -u <<<"$expected")
  [[ "$got" == "$expected" ]] || {
    printf 'site:\n%s\nexpected:\n%s\n' "$got" "$expected" >&2
    return 1
  }
}

# ss_run_script ARGS...: run the script from an empty directory. Fails the test
# (instead of reporting status 127) when the script does not exist.
# The tests use made-up kernels, so SUBSTITUTE_EXPECTED_PATH stands in for the
# one this checkout yields: by default the store_path of the description in
# ARGS, so that this comparison does not mask what a test checks. SS_EXPECTED
# overrides it; SS_EXPECTED=none leaves the variable unset.
# SUBSTITUTE_CONFIRMED_HASH is by default the description's nar_hash (a
# well-formed made-up one when there is none). SS_CONFIRMED overrides it, even
# when empty; SS_CONFIRMED=none leaves the variable unset.
ss_run_script() {
  if [[ ! -f "$SS_SCRIPT" ]]; then
    echo "scripts/make-substitute-site.sh does not exist" >&2
    return 1
  fi
  local expected=${SS_EXPECTED-} confirmed unset=() set=()
  if [[ -z "$expected" ]]; then
    expected=$(jq -er .store_path "${1-}/kernel.json" 2>/dev/null) ||
      expected=$(ss_store_path n)
  fi
  if [[ -n "${SS_CONFIRMED+x}" ]]; then
    confirmed=$SS_CONFIRMED
  else
    confirmed=$(jq -er .nar_hash "${1-}/kernel.json" 2>/dev/null) ||
      confirmed="sha256:$(printf '%052d' 0)"
  fi
  # env takes its -u options before any assignment.
  if [[ "$expected" == none ]]; then
    unset+=(-u SUBSTITUTE_EXPECTED_PATH)
  else
    set+=("SUBSTITUTE_EXPECTED_PATH=$expected")
  fi
  if [[ "$confirmed" == none ]]; then
    unset+=(-u SUBSTITUTE_CONFIRMED_HASH)
  else
    set+=("SUBSTITUTE_CONFIRMED_HASH=$confirmed")
  fi
  mkdir -p "$TEST_ROOT/cwd"
  cd "$TEST_ROOT/cwd" || return 1
  run --separate-stderr env "${unset[@]}" "${set[@]}" \
    timeout 300 bash "$SS_SCRIPT" "$@" </dev/null
}

# ss_assert_ok: the last run succeeded.
ss_assert_ok() {
  [[ "$status" -eq 0 ]] || {
    echo "exit status $status: $output $stderr" >&2
    return 1
  }
}

# ss_assert_refused OUT_DIR: the last run refused: nonzero, a message, and
# nothing at OUT_DIR or left beside it.
ss_assert_refused() {
  [[ "$status" -ne 0 && "$status" -ne 124 && -n "$stderr" ]] || {
    echo "exit status $status: $output $stderr" >&2
    return 1
  }
  [[ ! -e "$1" && -z "$(ls -A "${1%/*}")" ]] || {
    echo "something was written:" >&2
    find "${1%/*}" >&2
    return 1
  }
}
