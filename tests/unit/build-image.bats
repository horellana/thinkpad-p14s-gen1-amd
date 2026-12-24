#!/usr/bin/env bats
# ci/build-image.sh OUTDIR builds the CI image (the pinned Guix, the CI tools
# and a guix.git checkout) as an OCI layout and never publishes it.
# Fixtures: tests/fixtures/build-image/.

bats_require_minimum_version 1.5.0

setup() {
  load ../helpers/common
  load ../fixtures/build-image/lib
  common_setup
  bi_setup
}

teardown() {
  common_teardown
}

@test "CI-T115 a build pulls ci/channels.lock authenticated and ends with the reference of the image in OUTDIR" {
  bi_run
  echo "$output $stderr"
  [[ "$status" -eq 0 ]]

  bi_logged '^guix pull '
  if bi_logged '^guix pull .*--disable-authentication'; then
    echo "guix pull ran without authentication" >&2
    return 1
  fi
  [[ "$(sed -n 's/^guix-channels //p' "$STUB_LOG" | sort -u)" == "$REPO_ROOT/ci/channels.lock" ]]

  local digest manifest config layer
  digest=$(bi_image_digest)
  [[ "${lines[-1]}" == "$BI_NAME@$digest" ]]
  [[ -f "$BI_OUT/oci-layout" ]]
  bi_check_blob "$digest"
  manifest=$(bi_blob "$digest")
  config=$(jq -er .config.digest "$manifest")
  bi_check_blob "$config"

  # The Guix layer and the checkout layer, both declared by the config.
  [[ "$(jq '.layers | length' "$manifest")" -eq 2 ]]
  local -a diff_ids=()
  for layer in 0 1; do
    bi_layer_tar "$layer" "$TEST_ROOT/layer.tar"
    layer=$(sha256sum "$TEST_ROOT/layer.tar")
    diff_ids+=("sha256:${layer%% *}")
  done
  [[ "$(jq -r '.rootfs.diff_ids[]' "$(bi_blob "$config")")" == "$(printf '%s\n' "${diff_ids[@]}")" ]]
}

@test "CI-T116 a build never publishes: no registry destination, push or login" {
  bi_run
  echo "$output $stderr"
  [[ "$status" -eq 0 ]]
  run command grep -E 'docker://|(^| )(push|login|sync)( |$)' "$STUB_LOG"
  echo "$output"
  [[ "$status" -eq 1 ]]
}

@test "CI-T117 the packed checkout carries no reflogs and no name or email" {
  bi_run
  echo "$output $stderr"
  [[ "$status" -eq 0 ]]

  local n layers root="$TEST_ROOT/rootfs" blob
  mkdir -p "$root"
  layers=$(jq '.layers | length' "$(bi_blob "$(bi_image_digest)")")
  for ((n = 0; n < layers; n++)); do
    # The whole tar, so that file names and headers are searched too.
    bi_layer_tar "$n" "$TEST_ROOT/layer$n.tar"
    tar -C "$root" -xf "$TEST_ROOT/layer$n.tar"
  done

  # The checkout is in the image; otherwise the checks below prove nothing.
  local -a checkouts=("$root"/guix-ci/cache/guix/checkouts-v2/*/.git/config)
  [[ -f "${checkouts[0]}" ]]

  [[ -z "$(find "$root" -path '*/.git/logs*')" ]]
  for blob in "$TEST_ROOT"/layer*.tar "$BI_OUT"/blobs/sha256/* "$BI_OUT/index.json"; do
    if command grep -aqF -e "$BI_PERSON" -e "$BI_EMAIL" "$blob"; then
      echo "personal data in $blob:" >&2
      command grep -raF -e "$BI_PERSON" -e "$BI_EMAIL" "$root" >&2 || true
      return 1
    fi
  done
}

@test "CI-T118 a failing guix pull fails the build and leaves no image" {
  export STUB_GUIX_PULL_FAIL=1
  bi_run
  bi_logged '^guix pull '
  bi_assert_no_image
}

@test "CI-T118 a failing guix pack fails the build and leaves no image" {
  export STUB_GUIX_PACK_FAIL=1
  bi_run
  bi_logged '^guix (.* )?pack( |$)'
  bi_assert_no_image
}

@test "CI-T118 a failing clone of guix.git fails the build and leaves no image" {
  export STUB_GIT_CLONE_FAIL=1
  bi_run
  bi_logged '^git (.* )?clone '
  bi_assert_no_image
}

@test "CI-T119 a checkout whose HEAD is not the pinned commit fails the build" {
  export STUB_HEAD=ffffffffffffffffffffffffffffffffffffffff
  [[ "$STUB_HEAD" != "$BI_PIN" ]]
  bi_run
  bi_logged '^git (.* )?clone '
  bi_assert_no_image
}

@test "CI-T118 a failing guix time-machine fails the build and leaves no image" {
  export STUB_GUIX_TIME_MACHINE_FAIL=1
  bi_run
  bi_logged '^guix time-machine '
  bi_assert_no_image
}

@test "CI-T120 the printed publish command needs no containers policy and its tag names the digest" {
  bi_run
  echo "$output $stderr"
  [[ "$status" -eq 0 ]]
  local digest expected
  digest=$(bi_image_digest)
  expected="skopeo --insecure-policy copy --preserve-digests oci:$BI_OUT:guix-${BI_PIN:0:12}"
  expected+=" docker://$BI_NAME:guix-${BI_PIN:0:12}-${digest:7:12}"
  [[ "$stderr" == *"$expected"* ]]
}

@test "CI-T121 a non-empty OUTDIR is refused and left as it was" {
  mkdir -p "$BI_OUT/blobs"
  echo mine >"$BI_OUT/blobs/file"
  echo mine >"$BI_OUT/index.json"
  bi_run
  echo "$output $stderr"
  [[ "$status" -ne 0 && "$status" -ne 124 ]]
  [[ "$stderr" == *"not an empty directory"* ]]
  [[ "$(cat "$BI_OUT/blobs/file" "$BI_OUT/index.json")" == $'mine\nmine' ]]
  [[ ! -s "$STUB_LOG" ]]
}
