#!/usr/bin/env bats
# scripts/make-substitute-site.sh ARTIFACT_DIR KEY_FILE OUT_DIR SITE_URL checks
# the exported kernel, signs it and writes the static substitute site, keeping
# up to four previous kernels of the live site. Which Guix it accepts and which
# kernel it drops first is in substitute-site-guix.bats.
# Fixtures: tests/fixtures/substitute-site/. guix is a stub and the live site is
# read over file://. What Guix accepts is in tests/integration.

# Variables and output from "run" are per test in bats.
# shellcheck disable=SC2030,SC2031,SC2154

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  load ../fixtures/substitute-site/common
  load ../fixtures/substitute-site/unit
  common_setup
  ss_setup
  NEW=$(ss_hash n)
  A=$(ss_hash a)
  B=$(ss_hash b)
  C=$(ss_hash c)
}

teardown() {
  common_teardown
}

# assert_refused_unsigned: refused before anything was signed.
assert_refused_unsigned() {
  ss_assert_refused "$SS_OUT"
  [[ "$(ss_signed)" -eq 0 ]] || {
    echo "the signer was called" >&2
    return 1
  }
}

@test "CI-T132 the first kernel gives a site with its narinfo, its unchanged archive and a one-entry index" {
  ss_artifact n
  ss_run
  ss_assert_ok
  ss_assert_site "$SS_OUT" "$NEW"
  cmp "$SS_ART/kernel.nar.zst" "$SS_OUT/$(ss_field "$SS_OUT/$NEW.narinfo" URL)"
  [[ "$(ss_field "$SS_OUT/$NEW.narinfo" StorePath)" == "$(ss_store_path n)" ]]
}

@test "CI-T133 under umask 077 the site still has directories 755 and files 644" {
  ss_artifact n
  ss_live a b
  umask 077
  ss_run
  umask 022
  ss_assert_ok
  ss_assert_site "$SS_OUT" "$NEW" "$A" "$B"
  run find "$SS_OUT" \( -type d ! -perm 755 \) -o \( -type f ! -perm 644 \)
  echo "$output"
  [[ "$status" -eq 0 && -z "$output" ]]
}

@test "CI-T134 an archive with a flipped byte is refused before signing" {
  ss_artifact n
  printf 'X' | dd of="$SS_ART/kernel.nar.zst" bs=1 seek=3 conv=notrunc status=none
  ss_run
  assert_refused_unsigned
}

@test "CI-T134 a truncated archive is refused before signing" {
  ss_artifact n
  truncate -s -5 "$SS_ART/kernel.nar.zst"
  ss_run
  assert_refused_unsigned
}

@test "CI-T134 a wrong archive_size is refused before signing" {
  ss_artifact n
  ss_edit '.archive_size += 1'
  ss_run
  assert_refused_unsigned
}

@test "CI-T135 a missing or non-JSON description is refused before signing" {
  ss_artifact n
  rm "${SS_ART:?}/kernel.json"
  ss_run
  assert_refused_unsigned
  echo '<html>not json</html>' >"$SS_ART/kernel.json"
  ss_run
  assert_refused_unsigned
}

@test "CI-T135 a description lacking any one field is refused before signing" {
  local field
  for field in commit guix_commit store_path nar_hash nar_size archive_sha256 archive_size references; do
    echo "without $field"
    ss_reset
    ss_artifact n
    ss_edit "del(.$field)"
    ss_run
    assert_refused_unsigned
  done
}

@test "CI-T135 a description with a malformed value is refused before signing" {
  local path filter
  path=$(ss_store_path n)
  local filters=(
    '.commit = "abc"'
    '.commit = ("g" * 40)'
    '.guix_commit = ("b" * 39)'
    ".store_path = \"$path/../$(ss_hash a)-bash-5.1\""
    ".store_path = \"$path/bzImage\""
    ".store_path = \"/gnu/store/../../tmp/${path##*/}\""
    ".store_path = \"/tmp/${path##*/}\""
    '.nar_hash = "sha256:abc"'
    '.nar_hash = "md5:" + ("1" * 52)'
    '.nar_size = "4096"'
    '.nar_size = -1'
    '.archive_sha256 = "abc"'
    '.archive_size = "big"'
    '.references = "none"'
    '.references = ["../../etc/passwd"]'
  )
  for filter in "${filters[@]}"; do
    echo "$filter"
    ss_reset
    ss_artifact n
    ss_edit "$filter"
    ss_run
    assert_refused_unsigned
  done
}

@test "CI-T136 a store path of another package is refused before signing" {
  local name
  for name in bash-5.1.16 linux-6.12.1 linux-thinkpad-p14s-gen1-amd \
    linux-thinkpad-p14s-gen1-amd-extra-7.3.6 not-linux-thinkpad-p14s-gen1-amd-7.3.6; do
    echo "$name"
    ss_reset
    ss_artifact n
    ss_edit ".store_path = \"$(ss_store_path n "$name")\""
    ss_run
    assert_refused_unsigned
  done
}

@test "CI-T137 a missing key file is refused" {
  ss_artifact n
  rm "${SS_KEY:?}"
  ss_run
  assert_refused_unsigned
}

@test "CI-T137 an empty key file is refused" {
  ss_artifact n
  : >"$SS_KEY"
  ss_run
  assert_refused_unsigned
}

@test "CI-T138 a key file with mode 640, 604 or 644 is refused" {
  local mode
  ss_artifact n
  for mode in 640 604 644; do
    echo "mode $mode"
    ss_reset
    chmod "$mode" "$SS_KEY"
    ss_run
    assert_refused_unsigned
  done
}

@test "CI-T138 a key file with mode 600 or 400 is accepted" {
  local mode
  ss_artifact n
  for mode in 600 400; do
    echo "mode $mode"
    ss_reset
    chmod "$mode" "$SS_KEY"
    ss_run
    ss_assert_ok
    ss_assert_site "$SS_OUT" "$NEW"
  done
}

@test "CI-T139 a missing public key is refused and named" {
  ss_artifact n
  export SUBSTITUTE_PUBLIC_KEY="$TEST_ROOT/keys/absent.pub"
  ss_run
  assert_refused_unsigned
  [[ "$stderr" == *"$SUBSTITUTE_PUBLIC_KEY"* ]]
}

@test "CI-T140 a signer that fails after partial output leaves no site" {
  ss_artifact n
  ss_live a
  export STUB_SIGN_FAIL=1
  ss_run
  [[ "$(ss_signed)" -ge 1 ]]
  ss_assert_refused "$SS_OUT"
}

# assert_no_marker: the key's content is in no output, logged command or file of
# the site.
assert_no_marker() {
  [[ "$output$stderr" != *"$SS_MARKER"* ]] || {
    echo "the key is in the output" >&2
    return 1
  }
  if command grep -raqF "$SS_MARKER" "$STUB_LOG" "$TEST_ROOT/w" "$TEST_ROOT/cwd"; then
    echo "the key is in a logged command line or a written file" >&2
    return 1
  fi
}

@test "CI-T141 the key's content appears in no output, site file or command line" {
  ss_artifact n
  ss_live a
  ss_run
  ss_assert_ok
  assert_no_marker

  ss_reset
  export STUB_SIGN_FAIL=1
  ss_run
  ss_assert_refused "$SS_OUT"
  assert_no_marker
  unset STUB_SIGN_FAIL

  ss_reset
  chmod 644 "$SS_KEY"
  ss_run
  ss_assert_refused "$SS_OUT"
  assert_no_marker

  ss_reset
  chmod 600 "$SS_KEY"
  ss_edit '.archive_size += 1'
  ss_run
  ss_assert_refused "$SS_OUT"
  assert_no_marker
}

@test "CI-T142 a non-empty OUT_DIR is refused and left as it was" {
  local before
  ss_artifact n
  mkdir -p "$SS_OUT/nar"
  echo mine >"$SS_OUT/nar/file"
  echo mine >"$SS_OUT/kernels.json"
  before=$(tree_checksum "$SS_OUT")
  ss_run
  [[ "$status" -ne 0 && "$status" -ne 124 && -n "$stderr" ]]
  [[ "$(tree_checksum "$SS_OUT")" == "$before" ]]
  [[ "$(ls -A "$TEST_ROOT/w")" == out ]]
}

@test "CI-T142 a wrong number of arguments is refused" {
  ss_artifact n
  ss_run_script
  assert_refused_unsigned
  ss_run_script "$SS_ART" "$SS_KEY" "$SS_OUT"
  assert_refused_unsigned
  ss_run_script "$SS_ART" "$SS_KEY" "$SS_OUT" "$SS_URL" extra
  assert_refused_unsigned
}

@test "CI-T143 a live site without an index gives a warning and only the new kernel" {
  ss_artifact n
  ss_run
  ss_assert_ok
  [[ -n "$stderr" ]]
  ss_assert_site "$SS_OUT" "$NEW"
}

# assert_unread: the live site could not be read: refused, nothing signed.
assert_unread() {
  assert_refused_unsigned
  [[ "$stderr" == *make-substitute-site* ]]
}

# What says nothing about what the site holds: no connection, a time limit, a
# broken transfer, a server error, a refusal.
UNREADABLE=(000 28 18 500 502 503 403 429)

@test "CI-T143 over HTTP a site without an index is a new one: only the new kernel is published" {
  ss_artifact n
  ss_over_http
  ss_run
  ss_assert_ok
  ss_assert_site "$SS_OUT" "$NEW"
  command grep -q '^curl .*https://site\.test/kernels\.json' "$STUB_LOG"
}

@test "CI-T143 over HTTP a listed kernel whose narinfo or archive is not found is dropped alone" {
  local missing
  ss_artifact n
  ss_over_http
  for missing in narinfo archive; do
    echo "no $missing"
    ss_reset
    ss_live a b
    case $missing in
      narinfo) STUB_HTTP="$A.narinfo=404" ;;
      archive) STUB_HTTP="$(ss_archive_of a)=404" ;;
    esac
    export STUB_HTTP
    ss_run
    ss_assert_ok
    [[ "$stderr" == *warning*"$A"* ]]
    ss_assert_site "$SS_OUT" "$NEW" "$B"
    ss_assert_kept b
  done
}

@test "CI-T143 an index that cannot be read fails the script and nothing is signed" {
  local status
  ss_artifact n
  ss_live a b
  ss_over_http
  for status in "${UNREADABLE[@]}"; do
    echo "kernels.json: $status"
    ss_reset
    export STUB_HTTP="kernels.json=$status"
    ss_run
    assert_unread
  done
}

@test "CI-T143 a listed kernel whose narinfo or archive cannot be fetched fails the script and nothing is signed" {
  local status what
  ss_artifact n
  # b is the second one: a is already fetched when the error comes
  ss_live a b
  ss_over_http
  for what in "$B.narinfo" "$(ss_archive_of b)"; do
    for status in "${UNREADABLE[@]}"; do
      echo "$what: $status"
      ss_reset
      export STUB_HTTP="$what=$status"
      ss_run
      assert_unread
    done
  done
}

@test "CI-T144 one previous kernel is kept byte for byte after the new one, which alone is signed" {
  ss_artifact n
  ss_live a
  ss_run
  ss_assert_ok
  ss_assert_site "$SS_OUT" "$NEW" "$A"
  ss_assert_kept a
  [[ "$(ss_signed)" -eq 1 ]]
}

@test "CI-T144 two previous kernels are kept byte for byte, in order, after the new one" {
  ss_artifact n
  ss_live b a
  ss_run
  ss_assert_ok
  ss_assert_site "$SS_OUT" "$NEW" "$B" "$A"
  ss_assert_kept a b
  [[ "$(ss_signed)" -eq 1 ]]
}

@test "CI-T145 with five previous kernels of one version the oldest leaves the index, its narinfo and its archive" {
  ss_artifact n
  ss_live a b c d f
  ss_run
  ss_assert_ok
  # ss_assert_site is exact: nothing of the fifth kernel is left.
  ss_assert_site "$SS_OUT" "$NEW" "$A" "$B" "$C" "$(ss_hash d)"
  ss_assert_kept a b c d
}

# assert_republished HASH...: the site lists HASH..., the first one being the
# new build of kernel a.
assert_republished() {
  ss_assert_ok
  ss_assert_site "$SS_OUT" "$@"
  cmp "$SS_ART/kernel.nar.zst" "$SS_OUT/$(ss_field "$SS_OUT/$A.narinfo" URL)"
}

@test "CI-T146 publishing a listed store path again lists it once, first, with the new narinfo" {
  ss_live b a
  ss_artifact a rebuilt
  ss_run
  assert_republished "$A" "$B"
  ss_assert_kept b
}

@test "CI-T146 publishing one of three listed store paths again keeps the other two" {
  ss_live b a c
  ss_artifact a rebuilt
  ss_run
  assert_republished "$A" "$B" "$C"
  ss_assert_kept b c
}

# ------------------------------------- repeated downloads (CI-T442 to CI-T444)
# Over HTTP, with STUB_HTTP "PATH=S1,S2,..." answering the attempts for PATH in
# turn (see fixtures/substitute-site/bin/curl). The previous kernels are a and b.

# Failures that say nothing about what the site holds and may pass.
PASSING=(000 28 18 500 502 503 504 429)

# downloads: the three kinds of download of the live site.
downloads() {
  printf '%s\n' kernels.json "$B.narinfo" "$(ss_archive_of b)"
}

# flaky: the live site of this group.
flaky() {
  ss_artifact n
  ss_live a b
  ss_over_http
}

# attempts PATH: the attempts for PATH and every pause of the run, in order, as
# "get" and "pause" words.
attempts() {
  awk -v p="$1" '$1 == "pause" || ($1 == "get" && $2 == p) { printf "%s%s", sep, $1; sep = " " }' \
    "$STUB_LOG.events"
}

# assert_attempts PATH WORDS
assert_attempts() {
  [[ "$(attempts "$1")" == "$2" ]] || {
    echo "$1: attempts and pauses '$(attempts "$1")', expected '$2'" >&2
    cat "$STUB_LOG.events" >&2
    return 1
  }
}

# assert_pauses_wait: no pause of the run is of zero seconds.
assert_pauses_wait() {
  run command grep -E '^pause (0*(\.0*)?[smhd]?)?$' "$STUB_LOG.events"
  [[ "$status" -eq 1 ]] || {
    echo "a pause of no time: $output" >&2
    return 1
  }
}

# answering PATH=ANSWERS: run against that site.
answering() {
  echo "STUB_HTTP=$1"
  ss_reset
  export STUB_HTTP=$1
  ss_run
}

# assert_full_publication: the new kernel and both previous ones, unchanged.
assert_full_publication() {
  ss_assert_ok
  ss_assert_site "$SS_OUT" "$NEW" "$A" "$B"
  ss_assert_kept a b
}

@test "CI-T442 a download that fails once and then answers gives a publication with every kernel, after one pause" {
  local what failure
  flaky
  for what in $(downloads); do
    for failure in "${PASSING[@]}"; do
      answering "$what=$failure,ok"
      assert_full_publication
      assert_attempts "$what" "get pause get"
      assert_pauses_wait
    done
  done
}

@test "CI-T442 a download that answers at the third attempt gives a publication with every kernel" {
  local what
  flaky
  for what in $(downloads); do
    answering "$what=18,503,ok"
    assert_full_publication
    assert_attempts "$what" "get pause get pause get"
    assert_pauses_wait
  done
}

@test "CI-T442 each download has its own three attempts" {
  flaky
  # every request of the run fails twice before it answers
  answering "*=503,503,ok"
  assert_full_publication
  [[ "$(command grep -c '^get ' "$STUB_LOG.events")" -eq 15 ]]
  [[ "$(command grep -c '^pause ' "$STUB_LOG.events")" -eq 10 ]]
}

@test "CI-T443 a download that fails three times fails the script, with no fourth attempt, no last pause and nothing signed" {
  local what failure
  flaky
  for what in $(downloads); do
    for failure in "${PASSING[@]}"; do
      # a fourth attempt would get an answer
      answering "$what=$failure,$failure,$failure,ok"
      assert_unread
      assert_attempts "$what" "get pause get pause get"
      assert_pauses_wait
    done
  done
}

@test "CI-T444 what the site does not have is asked for only once" {
  local what
  flaky
  for what in $(downloads); do
    # a second attempt would find it
    answering "$what=404,ok"
    ss_assert_ok
    assert_attempts "$what" "get"
  done
}

@test "CI-T444 a file that a file:// site does not have is asked for only once" {
  local archive
  ss_artifact n
  ss_live a b
  archive=$(ss_archive_of a)
  rm "${SS_LIVE:?}/${B:?}.narinfo" "${SS_LIVE:?}/${archive:?}"
  ss_run
  ss_assert_ok
  ss_assert_site "$SS_OUT" "$NEW"
  assert_attempts "$SS_URL/$B.narinfo" "get"
  assert_attempts "$SS_URL/$archive" "get"

  ss_reset
  rm "${SS_LIVE:?}/kernels.json"
  ss_run
  ss_assert_ok
  ss_assert_site "$SS_OUT" "$NEW"
  assert_attempts "$SS_URL/kernels.json" "get"
}

@test "CI-T444 nothing of a broken transfer is used when the next attempt says not found" {
  local archive
  flaky
  archive=$(ss_archive_of b)

  answering "kernels.json=18,404,ok"
  ss_assert_ok
  ss_assert_site "$SS_OUT" "$NEW"
  assert_attempts kernels.json "get pause get"

  answering "$B.narinfo=18,404,ok"
  ss_assert_ok
  ss_assert_site "$SS_OUT" "$NEW" "$A"
  assert_attempts "$B.narinfo" "get pause get"

  answering "$archive=18,404,ok"
  ss_assert_ok
  ss_assert_site "$SS_OUT" "$NEW" "$A"
  assert_attempts "$archive" "get pause get"
}

@test "CI-T147 an index that is not JSON, too large or of an unknown schema fails the script and nothing is signed" {
  local index
  ss_artifact n
  ss_live a b
  for index in '<html><body>Sign in to this network</body></html>' '' \
    "{\"schema\":2,\"kernels\":[\"$A\",\"$B\"]}" \
    "{\"kernels\":[\"$A\",\"$B\"]}" \
    "{\"schema\":1,\"kernels\":[\"$A\"],\"pad\":\"$(printf '%070000d' 0)\"}"; do
    echo "${index:0:80}"
    ss_reset
    printf '%s\n' "$index" >"$SS_LIVE/kernels.json"
    ss_run
    assert_refused_unsigned
  done
}

@test "CI-T147 an index holding path names is not followed: refused, no such request and nothing written" {
  ss_artifact n
  ss_live a
  # Files a naive reader would find and copy.
  cp "$SS_LIVE/$A.narinfo" "$TEST_ROOT/escape.narinfo"
  mkdir "$SS_LIVE/sub"
  cp "$SS_LIVE/$A.narinfo" "$SS_LIVE/sub/escape.narinfo"
  ss_live_index "$A" ../escape sub/escape ../../escape
  ss_run
  assert_refused_unsigned
  run command grep -E '^curl .*escape' "$STUB_LOG"
  echo "$output"
  [[ "$status" -eq 1 ]]
  [[ "$(find "$TEST_ROOT" -name '*escape*' | wc -l)" -eq 2 ]]
}

# drop_one: with previous kernels a (broken by the caller) and b, only a is
# dropped, with a warning.
drop_one() {
  ss_run
  ss_assert_ok
  [[ -n "$stderr" ]]
  ss_assert_site "$SS_OUT" "$NEW" "$B"
  ss_assert_kept b
}

@test "CI-T148 a previous kernel without a narinfo is dropped alone" {
  ss_artifact n
  ss_live a b
  rm "${SS_LIVE:?}/${A:?}.narinfo"
  drop_one
}

@test "CI-T148 a previous kernel whose narinfo does not verify is dropped alone" {
  ss_artifact n
  ss_live a b
  sed -i 's/^NarSize: .*/NarSize: 101/' "$SS_LIVE/$A.narinfo"
  drop_one
}

@test "CI-T148 a previous kernel signed for another public key is dropped alone" {
  ss_artifact n
  echo "fake public key zero" >"$TEST_ROOT/keys/old.pub"
  SUBSTITUTE_PUBLIC_KEY="$TEST_ROOT/keys/old.pub" ss_live_kernel a
  ss_live_kernel b
  ss_live_index "$A" "$B"
  drop_one
}

@test "CI-T148 a previous kernel without its archive is dropped alone" {
  local archive
  ss_artifact n
  ss_live a b
  archive=$(ss_archive_of a)
  rm "${SS_LIVE:?}/${archive:?}"
  drop_one
}

@test "CI-T148 a previous kernel with a truncated archive is dropped alone" {
  ss_artifact n
  ss_live a b
  truncate -s -4 "$SS_LIVE/$(ss_archive_of a)"
  drop_one
}

# move_archive_of_a URL FILE: put a's archive at FILE and point its narinfo at
# URL (which is not signed, so it still verifies).
move_archive_of_a() {
  local old
  old=$(ss_archive_of a)
  mkdir -p "${2%/*}"
  mv "$SS_LIVE/$old" "$2"
  sed -i "s|^URL: .*|URL: $1|" "$SS_LIVE/$A.narinfo"
}

@test "CI-T148 a previous kernel with an absolute URL is dropped alone" {
  local name
  ss_artifact n
  ss_live a b
  name=$(ss_archive_of a)
  name=${name#nar/}
  move_archive_of_a "file://$TEST_ROOT/elsewhere/$name" "$TEST_ROOT/elsewhere/$name"
  drop_one
  run command grep -F elsewhere "$STUB_LOG"
  [[ "$status" -eq 1 ]]
}

@test "CI-T148 a previous kernel with a URL outside nar/ is dropped alone" {
  local name url case_dir
  ss_artifact n
  for url in other nar/../other ../outside; do
    echo "URL under $url/"
    ss_reset
    # A live site of its own for each form.
    case_dir="$TEST_ROOT/case.${url//[.\/]/_}"
    SS_LIVE="$case_dir/live"
    SS_URL="file://$SS_LIVE"
    mkdir -p "$SS_LIVE/nar"
    ss_live a b
    name=$(ss_archive_of a)
    name=${name#nar/}
    case $url in
      ../outside) move_archive_of_a "$url/$name" "$case_dir/outside/$name" ;;
      *) move_archive_of_a "$url/$name" "$SS_LIVE/other/$name" ;;
    esac
    drop_one
    [[ "$(ls -A "$TEST_ROOT/w")" == out ]]
  done
}

@test "CI-T149 every request to the live site has a connect timeout and a total timeout" {
  ss_artifact n
  ss_live a b
  ss_run
  ss_assert_ok
  ss_assert_site "$SS_OUT" "$NEW" "$A" "$B"
  command grep -q '^curl ' "$STUB_LOG"
  local line
  while IFS= read -r line; do
    echo "$line"
    [[ "$line " == *" --connect-timeout"[\ =][0-9]* ]]
    [[ "$line " == *" --max-time"[\ =][0-9]* ]]
  done < <(command grep '^curl ' "$STUB_LOG")
}

# Only the kernel this checkout yields is signed. ss_run_script normally sets
# SUBSTITUTE_EXPECTED_PATH to the description's store path; SS_EXPECTED chooses
# another, and "none" leaves the helper (stubbed) to compute it.

helper_calls() { command grep '^guix .*expected-kernel\.scm' "$STUB_LOG" || true; }

# assert_names PATH...: the message names each of them.
assert_names() {
  local path
  for path in "$@"; do
    [[ "$stderr" == *"$path"* ]] || {
      echo "$path is not named: $stderr" >&2
      return 1
    }
  done
}

@test "CI-T182 the expected kernel is signed, without running the helper when the variable names it" {
  ss_artifact n
  SS_EXPECTED=$(ss_store_path n)
  ss_run
  ss_assert_ok
  ss_assert_site "$SS_OUT" "$NEW"
  [[ -z "$(helper_calls)" ]]
}

@test "CI-T183 a kernel of the same name and version with another hash is refused, naming both paths" {
  ss_artifact n
  SS_EXPECTED=$(ss_store_path a)
  ss_run
  assert_refused_unsigned
  assert_names "$(ss_store_path n)" "$(ss_store_path a)"
}

@test "CI-T184 a kernel of another version is refused, naming both paths" {
  ss_artifact n
  SS_EXPECTED=$(ss_store_path n linux-thinkpad-p14s-gen1-amd-7.3.7)
  ss_run
  assert_refused_unsigned
  assert_names "$(ss_store_path n)" "$SS_EXPECTED"
}

@test "CI-T185 a failing helper refuses, even if it printed the right path" {
  ss_artifact n
  SS_EXPECTED=none
  STUB_EXPECTED_OUTPUT="$(ss_store_path n)"$'\n'
  export STUB_EXPECTED_OUTPUT STUB_EXPECTED_STATUS=1
  ss_run
  assert_refused_unsigned
  [[ -n "$(helper_calls)" ]]
}

@test "CI-T186 a helper that prints nothing refuses" {
  ss_artifact n
  SS_EXPECTED=none
  export STUB_EXPECTED_OUTPUT=''
  ss_run
  assert_refused_unsigned
  [[ -n "$(helper_calls)" ]]
}

@test "CI-T187 a helper that prints garbage or two lines refuses" {
  local path other printed
  path=$(ss_store_path n)
  other=$(ss_store_path a)
  SS_EXPECTED=none
  for printed in "error: no such package"$'\n' "$path"$'\n'"$other"$'\n' \
    "$other"$'\n'"$path"$'\n' "$path/bzImage"$'\n'; do
    echo "helper prints: $printed"
    ss_reset
    ss_artifact n
    export STUB_EXPECTED_OUTPUT="$printed"
    ss_run
    assert_refused_unsigned
    [[ -n "$(helper_calls)" ]]
  done
}

@test "CI-T187 a helper that prints another package's path refuses a description naming it" {
  ss_artifact n
  ss_edit ".store_path = \"$(ss_store_path n bash-5.1.16)\""
  SS_EXPECTED=none
  STUB_EXPECTED_OUTPUT="$(ss_store_path n bash-5.1.16)"$'\n'
  export STUB_EXPECTED_OUTPUT
  ss_run
  assert_refused_unsigned
}

@test "CI-T188 without the variable the expected path comes from the helper, run on this checkout's channel" {
  ss_artifact n
  SS_EXPECTED=none
  STUB_EXPECTED_OUTPUT="$(ss_store_path n)"$'\n'
  export STUB_EXPECTED_OUTPUT
  ss_run
  ss_assert_ok
  ss_assert_site "$SS_OUT" "$NEW"
  [[ "$(helper_calls)" == \
    "guix repl -L $REPO_ROOT/channel -- $REPO_ROOT/scripts/lib/expected-kernel.scm" ]]

  # Its answer decides.
  ss_reset
  STUB_EXPECTED_OUTPUT="$(ss_store_path a)"$'\n'
  ss_run
  assert_refused_unsigned
  assert_names "$(ss_store_path n)" "$(ss_store_path a)"
}

@test "CI-T189 a description with any reference is refused before signing" {
  local reference
  for reference in "$(ss_store_path c bash-5.1.16)" "$(ss_store_path n)"; do
    echo "reference: $reference"
    ss_reset
    ss_artifact n
    ss_edit ".references = [\"$reference\"]"
    ss_run
    assert_refused_unsigned
  done
}

@test "CI-T190 previous kernels with other paths than the expected one are kept" {
  ss_artifact n
  ss_live_kernel a linux-thinkpad-p14s-gen1-amd-7.3.5
  ss_live_kernel b
  ss_live_index "$A" "$B"
  SS_EXPECTED=$(ss_store_path n)
  ss_run
  ss_assert_ok
  ss_assert_site "$SS_OUT" "$NEW" "$A" "$B"
  ss_assert_kept a b
}

@test "CI-T191 no workflow sets or mentions SUBSTITUTE_EXPECTED_PATH" {
  [[ -f "$REPO_ROOT/.github/workflows/kernel-build.yml" ]]
  run command grep -rF SUBSTITUTE_EXPECTED_PATH "$REPO_ROOT/.github"
  echo "$output"
  [[ "$status" -eq 1 ]]
}
