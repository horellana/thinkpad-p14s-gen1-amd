# shellcheck shell=bash
# Fixtures for tests/unit/ci-setup.bats (ci/setup-guix.sh). Load after
# tests/helpers/common. Everything is generated at test time, offline.
#
# The script runs with CI_GUIX_ROOT=$TEST_ROOT/root: the image is extracted
# there, and the profile, the daemon socket and guix-ci are looked up there. The
# tests run on a real Guix System, so nothing here ever points it at /.

CS_FIXTURES="$REPO_ROOT/tests/fixtures/ci-setup"
CS_REF="docker.io/fixture/guix-ci@sha256:$(printf 'a1b2%.0s' {1..16})"
CS_CHANNEL_COMMIT=0000000000000000000000000000000000000000
CS_PROFILE_REL=var/guix/profiles/per-user/root/guix-profile
CS_CHECKOUT=checkouts-v2/fixturecheckouthash/marker
CS_CHECKOUT2=checkouts-v2/fixtureotherhash/marker

# cs_write_image_guix FILE COMMIT: the guix inside the image. It logs its calls
# as "image-guix ...", records the keys it is told to authorize, and describes
# the profile it is given as being at COMMIT.
cs_write_image_guix() {
  {
    echo '#!/usr/bin/env bash'
    echo "commit=$2"
    cat <<'STUB'
set -euo pipefail
echo "image-guix $*" >>"${STUB_LOG:?}"
case "${1:-}" in
  archive)
    if [[ "$*" == *--authorize* ]]; then
      key=$(cat)
      echo "authorized $key" >>"$STUB_LOG"
    fi
    ;;
  describe)
    profile='' format=''
    shift
    while (($# > 0)); do
      case $1 in
        --profile=*) profile=${1#*=} ;;
        --format=*) format=${1#*=} ;;
        --profile | -p) profile=$2; shift ;;
        --format | -f) format=$2; shift ;;
        -p*) profile=${1#-p} ;;
        -f*) format=${1#-f} ;;
      esac
      shift
    done
    want=${CI_GUIX_ROOT:?}/var/guix/profiles/per-user/root/guix-profile
    if [[ -z "$profile" || "$(readlink -f "$profile")" != "$(readlink -f "$want")" ]]; then
      echo "image guix: describe without the image's profile" >&2
      exit 1
    fi
    if [[ "$format" == json ]]; then
      printf '[{"name":"guix","url":"https://git.guix.gnu.org/guix.git","branch":"master","commit":"%s"}]\n' "$commit"
    else
      printf '  guix %s\n    commit: %s\n' "${commit:0:7}" "$commit"
    fi
    ;;
esac
STUB
  } >"$1"
  chmod 755 "$1"
}

# cs_build_image COMMIT: the file system "docker export" streams, holding a
# Guix at COMMIT, plus content that must not be extracted (etc, home, var/log,
# ...). The profile links are relative so that they resolve under any root.
# guix-ci/channels.lock always equals the repository's lock, whatever COMMIT is:
# only the profile says which Guix the image really holds.
cs_build_image() {
  local img="$CS_OUT/image" store profile k
  rm -rf "$img"
  store="$img/gnu/store/00000000000000000000000000000000-guix-profile"
  profile="$img/var/guix/profiles/per-user/root"
  mkdir -p "$store/bin" "$store/share/guix" "$store/etc" "$profile" "$img/var/guix/db" \
    "$img/var/log" "$img/etc/guix" "$img/home/builder" "$img/dev" "$img/proc" \
    "$img/guix-ci/cache/guix/${CS_CHECKOUT%/*}" "$img/guix-ci/cache/guix/${CS_CHECKOUT2%/*}"
  cs_write_image_guix "$store/bin/guix" "$1"
  printf '#!/usr/bin/env bash\nexit 1\n' >"$store/bin/guix-daemon"
  chmod 755 "$store/bin/guix-daemon"
  for k in bordeaux ci; do
    echo "fixture-key-$k" >"$store/share/guix/$k.guix.gnu.org.pub"
  done
  echo "fixture store profile" >"$store/etc/profile"
  ln -s ../../../../../gnu/store/00000000000000000000000000000000-guix-profile \
    "$profile/guix-profile-1-link"
  ln -s guix-profile-1-link "$profile/guix-profile"
  echo "fixture db" >"$img/var/guix/db/db.sqlite"
  echo "fixture log" >"$img/var/log/image.log"
  : >"$img/.dockerenv"
  echo "fixture passwd" >"$img/etc/passwd"
  echo "fixture history" >"$img/home/builder/.bash_history"
  echo "fixture checkout" >"$img/guix-ci/cache/guix/$CS_CHECKOUT"
  echo "other checkout" >"$img/guix-ci/cache/guix/$CS_CHECKOUT2"
  cp "$CS_FIXTURES/channels.lock" "$img/guix-ci/channels.lock"
}

# cs_setup: call after common_setup. Builds the image, a repo copy (CS_REPO)
# with ci/channels.lock, ci/image.lock and ci/setup-guix.sh when it exists, the
# extraction root (CS_ROOT) and the stubs, and exports what the script reads.
cs_setup() {
  CS_WORK="$TEST_ROOT/work"
  CS_REPO="$TEST_ROOT/repo"
  CS_OUT="$TEST_ROOT/fixture-out"
  CS_ROOT="$TEST_ROOT/root"
  CS_PROFILE="$CS_ROOT/$CS_PROFILE_REL"
  mkdir -p "$CS_WORK/certs" "$CS_REPO/ci" "$CS_OUT" "$CS_ROOT" "$TEST_ROOT/runner"

  REAL_SLEEP="$(command -v sleep)"
  REAL_CHOWN="$(command -v chown)"
  export REAL_SLEEP REAL_CHOWN
  export PATH="$CS_FIXTURES/bin:$PATH"
  export STUB_LOG="$TEST_ROOT/stub.log"
  : >"$STUB_LOG"
  # A runner has neither: the user's caches and settings are under HOME.
  unset XDG_CACHE_HOME XDG_CONFIG_HOME
  unset CI_GUIX_IMAGE_LOCK CI_GUIX_PULL_TIMEOUT
  export CI_FIXTURE_OUT="$CS_OUT"
  export RUNNER_TEMP="$TEST_ROOT/runner"
  export GITHUB_PATH="$TEST_ROOT/github_path"
  : >"$GITHUB_PATH"
  export GITHUB_ENV="$TEST_ROOT/github_env"
  : >"$GITHUB_ENV"
  echo "placeholder CA bundle" >"$CS_WORK/certs/ca-certificates.crt"
  export CI_GUIX_CERT_DIR="$CS_WORK/certs"
  export CI_GUIX_ROOT="$CS_ROOT"

  cp "$CS_FIXTURES/channels.lock" "$CS_REPO/ci/channels.lock"
  echo "$CS_REF" >"$CS_REPO/ci/image.lock"
  if [[ -f "$REPO_ROOT/ci/setup-guix.sh" ]]; then
    cp "$REPO_ROOT/ci/setup-guix.sh" "$CS_REPO/ci/setup-guix.sh"
  fi
  cs_build_image "$CS_CHANNEL_COMMIT"
}

# cs_run: run the copied script from the root of the copy, bounded by
# CS_RUN_TIMEOUT seconds (default 60); sets status, output and stderr. Fails the
# test when the script does not exist or the root is not inside TEST_ROOT.
cs_run() {
  if [[ ! -f "$CS_REPO/ci/setup-guix.sh" ]]; then
    echo "ci/setup-guix.sh does not exist" >&2
    return 1
  fi
  if [[ "${CI_GUIX_ROOT:-}" != "$TEST_ROOT"/* ]]; then
    echo "refusing to run: CI_GUIX_ROOT is not inside TEST_ROOT" >&2
    return 1
  fi
  cd "$CS_REPO" || return 1
  run --separate-stderr timeout -k 5 "${CS_RUN_TIMEOUT:-60}" \
    bash "$CS_REPO/ci/setup-guix.sh" </dev/null
  printf 'status %s\nstderr:\n%s\n' "$status" "$stderr"
}

# cs_cleanup: stop a hung stub that survived, and fail if sudo refused anything.
cs_cleanup() {
  local pid
  if [[ -f "${CS_OUT:-}/hang.pids" ]]; then
    while read -r pid; do
      # Only our own 60 s sleep, in case the pid was reused.
      if [[ "$(tr '\0' ' ' 2>/dev/null <"/proc/$pid/cmdline")" == *"sleep 60 " ]]; then
        kill -KILL "$pid" 2>/dev/null || true
      fi
    done <"$CS_OUT/hang.pids"
  fi
  if [[ -f "${CS_OUT:-}/sudo.refused" ]]; then
    echo "sudo was asked to go outside TEST_ROOT:" >&2
    cat "$CS_OUT/sudo.refused" >&2
    return 1
  fi
}

# cs_calls REGEX: number of logged calls matching REGEX.
cs_calls() { command grep -cE -- "$1" "$STUB_LOG" || true; }

# cs_line REGEX: line number in the log of the first call matching REGEX.
cs_line() { command grep -nE -- "$1" "$STUB_LOG" | head -n 1 | cut -d: -f1; }

# cs_sleeps: the arguments of the logged sleeps, one per line.
cs_sleeps() { sed -n 's/^sleep //p' "$STUB_LOG"; }

# cs_prefill_github / cs_assert_github_untouched: GITHUB_PATH and GITHUB_ENV
# hold earlier content, and the script added nothing.
cs_prefill_github() {
  echo "/earlier/bin" >"$GITHUB_PATH"
  echo "EXISTING=1" >"$GITHUB_ENV"
}
cs_assert_github_untouched() {
  if [[ "$(cat "$GITHUB_PATH")" != /earlier/bin || "$(cat "$GITHUB_ENV")" != EXISTING=1 ]]; then
    printf 'GITHUB_PATH:\n%s\nGITHUB_ENV:\n%s\n' "$(cat "$GITHUB_PATH")" "$(cat "$GITHUB_ENV")" >&2
    return 1
  fi
}
