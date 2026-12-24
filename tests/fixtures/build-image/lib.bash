# shellcheck shell=bash
# status, output and stderr come from bats "run"; BI_NAME is used by the tests.
# shellcheck disable=SC2034,SC2154
# Fixtures for tests/unit/build-image.bats (ci/build-image.sh). Load after
# tests/helpers/common. guix, git, skopeo, docker, podman and curl are stubs
# (bin/): no daemon, no network, no real image.

BI_FIXTURES="$REPO_ROOT/tests/fixtures/build-image"
BI_SCRIPT="$REPO_ROOT/ci/build-image.sh"
BI_NAME="docker.io/horellanaf/guix-ci"
# Personal data the stub clone puts in its .git/config and reflogs.
BI_PERSON="Zebediah Fixtureperson"
BI_EMAIL="zebediah.fixtureperson@example.invalid"

# bi_setup: call after common_setup.
bi_setup() {
  BI_OUT="$TEST_ROOT/out"
  BI_PIN=$(sed -n 's/.*(commit "\([0-9a-f]\{40\}\)").*/\1/p' "$REPO_ROOT/ci/channels.lock")
  REAL_GIT=$(command -v git)
  export REAL_GIT BI_PIN BI_PERSON BI_EMAIL
  export PATH="$BI_FIXTURES/bin:$PATH"
  export STUB_LOG="$TEST_ROOT/stub.log"
  : >"$STUB_LOG"
  export BI_STORE="$TEST_ROOT/fake-store"
  export RUNNER_TEMP="$TEST_ROOT/runner"
  mkdir -p "$BI_STORE" "$RUNNER_TEMP" "$TEST_ROOT/cwd"
  # The real git behind the stub may not reach any remote or host config.
  export GIT_ALLOW_PROTOCOL=none GIT_CONFIG_NOSYSTEM=1
  unset CI_IMAGE_NAME STUB_HEAD STUB_GIT_CLONE_FAIL STUB_GUIX_PULL_FAIL STUB_GUIX_PACK_FAIL \
    STUB_GUIX_TIME_MACHINE_FAIL
}

# bi_run: run ci/build-image.sh OUTDIR from an unrelated directory. Fails the
# test (instead of reporting status 127) when the script does not exist.
bi_run() {
  if [[ ! -f "$BI_SCRIPT" ]]; then
    echo "ci/build-image.sh does not exist" >&2
    return 1
  fi
  cd "$TEST_ROOT/cwd" || return 1
  run --separate-stderr timeout 120 bash "$BI_SCRIPT" "$BI_OUT" </dev/null
}

bi_logged() { command grep -Eq "$1" "$STUB_LOG"; }

# bi_blob DIGEST: path of the blob in the output layout.
bi_blob() { printf '%s\n' "$BI_OUT/blobs/sha256/${1#sha256:}"; }

# bi_check_blob DIGEST: the blob exists and hashes to its name.
bi_check_blob() {
  local got
  got=$(sha256sum "$(bi_blob "$1")") || return 1
  [[ "sha256:${got%% *}" == "$1" ]] || {
    echo "blob $1 has content sha256:${got%% *}" >&2
    return 1
  }
}

# bi_image_digest: digest of the single manifest in index.json.
bi_image_digest() {
  jq -er 'if (.manifests | length) == 1 then .manifests[0].digest
          else error("index.json does not list exactly one image") end' \
    "$BI_OUT/index.json"
}

# bi_layer_tar N OUT: write layer N (0-based) of the image, uncompressed.
bi_layer_tar() {
  local manifest digest type
  manifest=$(bi_blob "$(bi_image_digest)")
  digest=$(jq -er ".layers[$1].digest" "$manifest") || return 1
  type=$(jq -er ".layers[$1].mediaType" "$manifest") || return 1
  bi_check_blob "$digest" || return 1
  case $type in
    *tar+gzip | *tar.gzip) gzip -dc "$(bi_blob "$digest")" >"$2" ;;
    *.tar) cp "$(bi_blob "$digest")" "$2" ;;
    *)
      echo "unsupported layer media type $type" >&2
      return 1
      ;;
  esac
}

# bi_assert_no_image: the build failed, printed no image reference and left no
# finished image in OUTDIR.
bi_assert_no_image() {
  [[ "$status" -ne 0 && "$status" -ne 124 ]] || {
    echo "exit status $status" >&2
    return 1
  }
  [[ "$output$stderr" != *@sha256:* ]] || {
    echo "an image reference was printed: $output $stderr" >&2
    return 1
  }
  [[ ! -e "$BI_OUT/index.json" ]] || {
    echo "$BI_OUT/index.json was left behind" >&2
    return 1
  }
}
