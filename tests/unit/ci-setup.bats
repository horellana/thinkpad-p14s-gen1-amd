#!/usr/bin/env bats
# ci/setup-guix.sh installs Guix on a runner from a prebuilt image pinned by
# digest in ci/image.lock, checks that it is the Guix pinned in ci/channels.lock
# and starts the daemon. Fixtures: tests/fixtures/ci-setup/.

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  load ../fixtures/ci-setup/lib
  common_setup
  cs_setup
}

teardown() {
  local rc=0
  cs_cleanup || rc=1
  common_teardown
  return "$rc"
}

@test "CI-T100 the setup pulls the locked image once, without waiting, adds its profile to PATH and leaves no container or image" {
  cs_run
  [[ "$status" -eq 0 ]]
  [[ "$(cs_calls '^docker pull ')" -eq 1 ]]
  local pull
  pull=$(command grep '^docker pull ' "$STUB_LOG")
  pull=${pull/ -q / }
  pull=${pull/ --quiet / }
  [[ "$pull" == "docker pull $CS_REF" ]]
  [[ -z "$(cs_sleeps)" ]]
  [[ "$(command grep -Fxc "$CS_PROFILE/bin" "$GITHUB_PATH")" -eq 1 ]]
  [[ -z "$(ls -A "$CS_OUT/docker/containers")" ]]
  [[ -z "$(ls -A "$CS_OUT/docker/images")" ]]
}

@test "CI-T101 a missing, empty, tag-only or short-digest image lock fails naming it, before any docker call" {
  # The default ci/image.lock stays valid: the override must be what is read.
  export CI_GUIX_IMAGE_LOCK="$CS_WORK/other-image.lock"
  local case
  for case in missing empty tag short; do
    rm -f "$CI_GUIX_IMAGE_LOCK"
    case $case in
      missing) ;;
      empty) : >"$CI_GUIX_IMAGE_LOCK" ;;
      tag) echo "docker.io/fixture/guix-ci:latest" >"$CI_GUIX_IMAGE_LOCK" ;;
      short) echo "${CS_REF%?}" >"$CI_GUIX_IMAGE_LOCK" ;;
    esac
    : >"$STUB_LOG"
    echo "case: $case"
    cs_run
    [[ "$status" -ne 0 ]]
    [[ "$stderr" == *"$CI_GUIX_IMAGE_LOCK"* ]]
    [[ "$(cs_calls '^docker ')" -eq 0 ]]
  done
}

@test "CI-T102 two failed pulls are retried after growing delays and each failure is reported" {
  export DOCKER_PULL_STATUSES="17 23"
  cs_run
  [[ "$status" -eq 0 ]]
  [[ "$(cs_calls '^docker pull ')" -eq 3 ]]
  local delays
  mapfile -t delays < <(cs_sleeps)
  echo "delays: ${delays[*]}"
  [[ "${#delays[@]}" -eq 2 ]]
  [[ "${delays[0]}" =~ ^[0-9]+$ && "${delays[1]}" =~ ^[0-9]+$ ]]
  ((delays[0] >= 15 && delays[0] <= 30))
  ((delays[1] >= 30 && delays[1] <= 45))
  [[ "$(printf '%s\n' "$stderr" | command grep -c 'exited with status 17')" -eq 1 ]]
  [[ "$(printf '%s\n' "$stderr" | command grep -c 'exited with status 23')" -eq 1 ]]
}

@test "CI-T103 the setup gives up after three failed pulls and installs nothing" {
  export DOCKER_PULL_STATUSES="19 19 19 19 19 19"
  cs_prefill_github
  cs_run
  [[ "$status" -ne 0 ]]
  [[ "$(cs_calls '^docker pull ')" -eq 3 ]]
  [[ "$(cs_sleeps | wc -l)" -eq 2 ]]
  [[ "$(printf '%s\n' "$stderr" | command grep -c 'exited with status 19')" -eq 3 ]]
  [[ "$(printf '%s\n' "$stderr" | tail -n 1)" == *"3 attempts"* ]]
  [[ "$(cs_calls '^docker (create|export)')" -eq 0 ]]
  [[ -z "$(ls -A "$CS_ROOT")" ]]
  cs_assert_github_untouched
}

@test "CI-T104 a pull that hangs is stopped after the pull timeout and retried" {
  export DOCKER_PULL_HANG_FIRST=1 CI_GUIX_PULL_TIMEOUT=1
  CS_RUN_TIMEOUT=30 cs_run
  [[ "$status" -eq 0 ]]
  [[ "$(cs_calls '^docker pull ')" -eq 2 ]]
  [[ "$(printf '%s\n' "$stderr" | command grep -c 'exited with status 124')" -eq 1 ]]
}

@test "CI-T105 an image holding another Guix commit than ci/channels.lock is rejected naming both commits" {
  local other=1111111111111111111111111111111111111111
  cs_build_image "$other"
  cs_prefill_github
  cs_run
  [[ "$status" -ne 0 ]]
  [[ "$stderr" == *"$other"* ]]
  [[ "$stderr" == *"$CS_CHANNEL_COMMIT"* ]]
  cs_assert_github_untouched
}

@test "CI-T106 a docker export that fails fails the setup and the daemon is not started" {
  export DOCKER_EXPORT_FAIL=1
  cs_prefill_github
  cs_run
  [[ "$status" -ne 0 ]]
  [[ "$(cs_calls '^docker export ')" -eq 1 ]]
  [[ "$(cs_calls '^systemd-run ')" -eq 0 ]]
  cs_assert_github_untouched
}

@test "CI-T107 only gnu, var/guix and guix-ci are extracted from the image" {
  cs_run
  [[ "$status" -eq 0 ]]
  local p
  for p in etc home dev proc .dockerenv var/log; do
    if [[ -e "$CS_ROOT/$p" ]]; then
      echo "extracted: $p" >&2
      return 1
    fi
  done
  [[ -f "$CS_ROOT/var/guix/db/db.sqlite" ]]
  [[ -d "$CS_ROOT/guix-ci" ]]
  # etc directories inside the store belong to the store.
  [[ -f "$CS_PROFILE/etc/profile" ]]
}

@test "CI-T108 both substitute keys are authorized, then the daemon starts with build users and isolation" {
  cs_run
  [[ "$status" -eq 0 ]]
  local started k line
  [[ "$(cs_calls '^systemd-run ')" -eq 1 ]]
  started=$(cs_line '^systemd-run ')
  for k in bordeaux ci; do
    line=$(cs_line "^authorized fixture-key-$k\$")
    [[ -n "$line" ]]
    ((line < started))
  done

  local argv i daemon='' group='' urls=''
  mapfile -t argv <"$CS_OUT/daemon.argv"
  for ((i = 0; i < ${#argv[@]}; i++)); do
    case ${argv[i]} in
      */guix-daemon) daemon=${argv[i]} ;;
      --build-users-group=*) group=${argv[i]#*=} ;;
      --build-users-group) group=${argv[i + 1]} ;;
      --substitute-urls=*) urls=${argv[i]#*=} ;;
      --substitute-urls) urls=${argv[i + 1]} ;;
    esac
  done
  [[ "$daemon" == "$CS_ROOT"/* && -x "$daemon" ]]
  [[ "$group" == guixbuild ]]
  [[ "$urls" == "https://bordeaux.guix.gnu.org https://ci.guix.gnu.org" ||
    "$urls" == "https://ci.guix.gnu.org https://bordeaux.guix.gnu.org" ]]
  [[ "$(cs_calls '--disable-chroot')" -eq 0 ]]
}

@test "CI-T109 a daemon whose socket never appears fails the setup after a bounded wait" {
  export CI_FIXTURE_NO_SOCKET=1
  cs_prefill_github
  CS_RUN_TIMEOUT=30 cs_run
  [[ "$status" -ne 0 && "$status" -ne 124 && "$status" -ne 137 ]]
  [[ "$(cs_calls '^systemd-run ')" -eq 1 ]]
  local polls
  polls=$(cs_sleeps | wc -l)
  echo "sleeps: $polls"
  ((polls >= 1 && polls <= 600))
  [[ "$stderr" =~ [Ss]ocket ]]
  cs_assert_github_untouched
}

@test "CI-T110 the user gets the image's Guix as their current Guix, with a writable checkout cache" {
  cs_run
  [[ "$status" -eq 0 ]]
  local current="$HOME/.config/guix/current"
  [[ -L "$current" ]]
  [[ "$(readlink -f "$current")" == "$(readlink -f "$CS_PROFILE")" ]]

  local cache="$HOME/.cache/guix" p
  [[ "$(cat "$cache/$CS_CHECKOUT")" == "fixture checkout" ]]
  for p in "$cache" "$cache/checkouts-v2" "$cache/${CS_CHECKOUT%/*}" "$cache/$CS_CHECKOUT"; do
    [[ ! -L "$p" && -O "$p" && -w "$p" ]]
  done
  # The files come out of the export owned by root, which an unprivileged test
  # cannot reproduce: require the recursive change of owner to the user.
  local user="($(id -u)|$(id -un))(:($(id -g)|$(id -gn))?)?"
  [[ "$(cs_calls "^chown (.* )?(-R|--recursive) (.* )?$user (.* )?$HOME/\\.cache(/guix(/checkouts-v2)?)?/?( |\$)")" -ge 1 ]]
}

# Guix deletes a cached checkout whose directory was not modified for 90 days,
# and would then clone it from the network.
@test "CI-T112 the installed checkouts have a current modification time, so Guix does not expire them" {
  # Premise: the export itself delivers the checkouts dated 1970.
  local premise="$CS_WORK/premise" id dir
  mkdir -p "$premise"
  docker pull -q "$CS_REF"
  id=$(docker create "$CS_REF" /none)
  docker export -o "$premise/image.tar" "$id"
  tar -C "$premise" -xf "$premise/image.tar" guix-ci
  for dir in "${CS_CHECKOUT%/*}" "${CS_CHECKOUT2%/*}"; do
    [[ "$(stat -c %Y "$premise/guix-ci/cache/guix/$dir")" -eq 0 ]]
  done
  rm -rf "$CS_OUT/docker"
  : >"$STUB_LOG"

  local start mtime
  start=$(date +%s)
  cs_run
  [[ "$status" -eq 0 ]]
  local dirs=("$HOME/.cache/guix/checkouts-v2"/*/)
  [[ "${#dirs[@]}" -eq 2 ]]
  for dir in "${dirs[@]}"; do
    mtime=$(stat -c %Y "$dir")
    if ((mtime < start - 2)); then
      echo "stale: $dir has mtime $mtime, the run started at $start" >&2
      return 1
    fi
  done
}

@test "CI-T111 ci/image.lock is a single docker.io reference pinned by digest" {
  local f="$REPO_ROOT/ci/image.lock"
  [[ -f "$f" ]]
  [[ "$(wc -l <"$f")" -eq 1 ]]
  [[ "$(cat "$f")" =~ ^docker\.io/[a-z0-9._-]+(/[a-z0-9._-]+)+@sha256:[0-9a-f]{64}$ ]]
}

@test "CI-T14 ci/channels.lock pins one authenticated guix channel outside channel/" {
  local f="$REPO_ROOT/ci/channels.lock" flat
  [[ -f "$f" ]]
  [[ ! -e "$REPO_ROOT/channel/channels.lock" ]]
  [[ "$(command grep -oE '\(channel([[:space:]]|$)' "$f" | wc -l)" -eq 1 ]]
  command grep -qE "\(name '?guix\)" "$f"
  command grep -qE '\(commit "[0-9a-f]{40}"\)' "$f"
  command grep -q '"9edb3f66fd807b096b48283debdcddccfea34bad"' "$f"
  flat=$(tr -s '[:space:]' ' ' <"$f")
  [[ "$flat" == *'"BBB0 2DDF 2CEA F6A8 0D1D E643 A2A0 6DF2 A33A 54FA"'* ]]
}

@test "CI-T16 a run leaves the repo copy unchanged" {
  local before
  before=$(tree_checksum "$CS_REPO")
  cs_run
  [[ "$status" -eq 0 ]]
  [[ "$(tree_checksum "$CS_REPO")" == "$before" ]]
}

# assert_refused_before_download: the script failed without calling docker.
assert_refused_before_download() {
  [[ "$status" -ne 0 ]]
  if command grep -q '^docker ' "$STUB_LOG"; then
    echo "docker was called" >&2
    return 1
  fi
}

@test "CI-T81 a successful run adds the CA settings for later steps to GITHUB_ENV" {
  echo "EXISTING=1" >"$GITHUB_ENV"
  cs_run
  [[ "$status" -eq 0 ]]
  local got expected
  got=$(sort "$GITHUB_ENV")
  expected=$(printf '%s\n' \
    "EXISTING=1" \
    "SSL_CERT_DIR=$CI_GUIX_CERT_DIR" \
    "SSL_CERT_FILE=$CI_GUIX_CERT_DIR/ca-certificates.crt" \
    "GIT_SSL_CAINFO=$CI_GUIX_CERT_DIR/ca-certificates.crt" | sort)
  [[ "$got" == "$expected" ]] || {
    printf 'GITHUB_ENV holds:\n%s\n' "$got" >&2
    return 1
  }
}

@test "CI-T82 an unset GITHUB_ENV stops the setup before any download" {
  unset GITHUB_ENV
  cs_run
  assert_refused_before_download
  [[ "$stderr" == *"GITHUB_ENV is not set"* ]]
}

@test "CI-T83 a missing CA bundle stops the setup before any download" {
  rm "$CI_GUIX_CERT_DIR/ca-certificates.crt"
  echo "EXISTING=1" >"$GITHUB_ENV"
  cs_run
  assert_refused_before_download
  [[ "$stderr" == *"$CI_GUIX_CERT_DIR/ca-certificates.crt"* ]]
  [[ "$(cat "$GITHUB_ENV")" == "EXISTING=1" ]]
}

@test "CI-T84 an empty CA bundle stops the setup before any download" {
  : >"$CI_GUIX_CERT_DIR/ca-certificates.crt"
  echo "EXISTING=1" >"$GITHUB_ENV"
  cs_run
  assert_refused_before_download
  [[ "$stderr" == *"$CI_GUIX_CERT_DIR/ca-certificates.crt"* ]]
  [[ "$(cat "$GITHUB_ENV")" == "EXISTING=1" ]]
}
