#!/usr/bin/env bash
# Builds the CI image as an OCI layout in OUTDIR (absent or empty):
#   layer 1: "guix pack" of the Guix pinned in ci/channels.lock, with its store
#            database, plus the CI tools (ci/image-manifest.scm);
#   layer 2: under /guix-ci, a guix.git checkout at the pinned commit, complete
#            enough for "guix time-machine" not to need guix.git again.
# It never publishes: it prints the publish command and, as the last line of
# stdout, NAME@sha256:DIGEST (NAME: CI_IMAGE_NAME).
#
# Run it with the system guix and daemon on PATH and network access:
#   guix shell skopeo git jq -- ci/build-image.sh OUTDIR
# A real run takes about 10 GB in a scratch directory under TMPDIR (default
# /tmp), removed on exit. "guix pull" also uses the caller's Guix cache.
set -euo pipefail

die() {
  echo "build-image: $*" >&2
  exit 1
}

[[ $# -eq 1 && -n "$1" ]] || die "usage: ci/build-image.sh OUTDIR"
out=$(readlink -m -- "$1")
# skopeo reads a colon in an oci: reference as the start of the tag.
[[ "$out${TMPDIR:-}" != *:* ]] || die "OUTDIR and TMPDIR must not contain ':'"
if [[ -e "$out" ]]; then
  [[ -d "$out" && -z "$(ls -A "$out")" ]] || die "$out exists and is not an empty directory"
  out_existed=1
else
  out_existed=0
fi

for tool in guix git skopeo jq tar gzip sha256sum timeout; do
  command -v "$tool" >/dev/null || die "missing tool: $tool (see the header of this script)"
done

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
channels=$repo/ci/channels.lock
name=${CI_IMAGE_NAME:-docker.io/horellanaf/guix-ci}

guix_url=https://git.guix.gnu.org/guix.git
# The directory Guix caches $guix_url in: (url-cache-directory URL) from
# (guix git). It depends only on the URL.
checkout_name=7x37p6bub2newlthjx5kk2mco2aq44vxbqp5gwa3sifqxzfb3aqq

pin=$(sed -n 's/.*(commit "\([0-9a-f]\{40\}\)").*/\1/p' "$channels")
[[ "$pin" =~ ^[0-9a-f]{40}$ ]] || die "$channels does not pin exactly one commit"
command grep -qF "(url \"$guix_url\")" "$channels" ||
  die "$channels does not use $guix_url; update guix_url and checkout_name"
tag=guix-${pin:0:12}

work=''
filling=0
cleanup() {
  if ((filling)); then
    rm -rf "$out/blobs" "$out/oci-layout" "$out/index.json"
    ((out_existed)) || rmdir "$out" || true
  fi
  [[ -z "$work" ]] || rm -rf "$work"
}
trap cleanup EXIT
work=$(mktemp -d "${TMPDIR:-/tmp}/guix-ci-image.XXXXXX")
work=$(readlink -f "$work")

# retry COMMAND...: up to 3 attempts; git.guix.gnu.org often answers 504.
retry() {
  local n
  for n in 1 2 3; do
    "$@" && return 0
    echo "build-image: attempt $n of 3 failed: $*" >&2
    ((n == 3)) || sleep $((n * 5))
  done
  return 1
}

# The pinned Guix, authenticated.
profile=$work/guix
retry timeout -k 30 3600 guix pull --channels="$channels" --profile="$profile" >&2 ||
  die "guix pull failed"
pinned_guix=$profile/bin/guix

# Layer 1. The profile name is the one ci/setup-guix.sh looks for.
CI_IMAGE_GUIX_PROFILE=$profile CI_IMAGE_REPO=$repo \
  timeout -k 30 7200 "$pinned_guix" pack -f docker --localstatedir \
  --profile-name=guix-profile -C zstd --image-tag="$tag" \
  -m "$repo/ci/image-manifest.scm" --root="$work/pack" >&2 ||
  die "guix pack failed"

# The checkout for layer 2.
cache=$work/cache
checkout=$cache/guix/checkouts-v2/$checkout_name
mkdir -p "${checkout%/*}"
clone_pin() {
  rm -rf "$checkout" &&
    timeout -k 30 1800 git clone --filter=blob:none "$guix_url" "$checkout" >&2 &&
    timeout -k 30 600 git -C "$checkout" reset -q --hard "$pin" >&2
}
retry clone_pin || die "cannot clone $guix_url"
head=$(git -C "$checkout" rev-parse HEAD)
[[ "$head" == "$pin" ]] || die "checkout HEAD is $head, not the pinned commit $pin"

# A partial clone lacks objects Guix needs. One online time-machine run of the
# pinned guix fetches them; it evaluates the package from a snapshot of this
# channel, as tests/integration/package-eval.bats does.
snapshot=$work/channel-repo
mkdir "$snapshot"
cp -R "$repo/.guix-channel" "$repo/channel" "$snapshot/"
git -C "$snapshot" init -q -b master
git -C "$snapshot" add -A
git -C "$snapshot" -c user.name=ci -c user.email=ci@example.invalid \
  -c commit.gpgsign=false commit -q -m snapshot
{
  printf '(append (list (channel (name (quote thinkpad-p14s-gen1-amd))\n'
  printf '                       (url "file://%s")\n' "$snapshot"
  printf '                       (branch "master")))\n'
  cat "$channels"
  printf ')\n'
} >"$work/time-machine.scm"
XDG_CACHE_HOME=$cache retry timeout -k 30 3600 "$pinned_guix" time-machine \
  -C "$work/time-machine.scm" --disable-authentication \
  -- build -d linux-thinkpad-p14s-gen1-amd >&2 ||
  die "guix time-machine failed"

# If Guix cloned guix.git elsewhere, checkout_name is stale and the image would
# carry a checkout Guix never reads.
for dir in "${checkout%/*}"/*/; do
  [[ "${dir%/}" != "$checkout" ]] || continue
  url=$(git config --file "$dir.git/config" --get remote.origin.url || true)
  [[ "$url" != "$guix_url" ]] || die "Guix cloned $guix_url into $dir; update checkout_name"
done

# Reflogs, hooks and a [user] section can hold the builder's name and email.
rm -rf "$checkout/.git/logs" "$checkout/.git/hooks" \
  "$checkout/.git/FETCH_HEAD" "$checkout/.git/ORIG_HEAD"
if git config --file "$checkout/.git/config" --get-regexp '^user\.' >/dev/null; then
  git config --file "$checkout/.git/config" --remove-section user
fi

# Convert the pack. The policy only covers this local copy: the build host may
# have no containers policy.
oci=$work/oci
mkdir "$work/tmp"
echo '{"default":[{"type":"insecureAcceptAnything"}]}' >"$work/policy.json"
skopeo --policy "$work/policy.json" --tmpdir "$work/tmp" copy \
  "docker-archive:$(readlink -f "$work/pack")" "oci:$oci:$tag" >&2 ||
  die "skopeo cannot convert the pack"

# Layer 2: append the checkout to the OCI layout.
root=$work/layer
mkdir -p "$root/guix-ci/cache/guix/checkouts-v2"
mv "$checkout" "$root/guix-ci/cache/guix/checkouts-v2/"
cp "$channels" "$root/guix-ci/channels.lock"
tar -C "$root" --sort=name --owner=0 --group=0 --numeric-owner --mtime=@1 \
  --mode=u+rw,go+rX,go-w -cf "$work/layer.tar" guix-ci

blob_path() { printf '%s\n' "$oci/blobs/sha256/${1#sha256:}"; }
sha256_of() {
  local sum
  sum=$(sha256sum "$1")
  echo "sha256:${sum%% *}"
}
# add_blob FILE: move FILE into the layout; sets digest and size.
add_blob() {
  digest=$(sha256_of "$1")
  size=$(stat -c %s "$1")
  mv "$1" "$(blob_path "$digest")"
}

old_manifest=$(blob_path "$(jq -er '.manifests[0].digest' "$oci/index.json")")
old_config=$(blob_path "$(jq -er '.config.digest' "$old_manifest")")

diff_id=$(sha256_of "$work/layer.tar")
gzip -n "$work/layer.tar"
add_blob "$work/layer.tar.gz"
layer_digest=$digest layer_size=$size

jq -c --arg diff_id "$diff_id" '
  .rootfs.diff_ids += [$diff_id]
  | .history += [{created: "1970-01-01T00:00:01Z", created_by: "ci/build-image.sh",
                  comment: "guix.git checkout"}]' "$old_config" >"$work/config.json"
add_blob "$work/config.json"

jq -c --arg config "$digest" --argjson config_size "$size" \
  --arg layer "$layer_digest" --argjson layer_size "$layer_size" '
  .config.digest = $config | .config.size = $config_size
  | .layers += [{mediaType: "application/vnd.oci.image.layer.v1.tar+gzip",
                 digest: $layer, size: $layer_size}]' "$old_manifest" >"$work/manifest.json"
add_blob "$work/manifest.json"

jq -c --arg digest "$digest" --argjson size "$size" \
  '.manifests[0].digest = $digest | .manifests[0].size = $size' \
  "$oci/index.json" >"$work/index.json"
mv "$work/index.json" "$oci/index.json"
rm "$old_manifest" "$old_config"

# Fill OUTDIR, index.json last.
filling=1
mkdir -p "$out"
cp -R "$oci/blobs" "$oci/oci-layout" "$out/"
cp "$oci/index.json" "$out/"
filling=0

# The digest in the published tag keeps a rebuild from moving an older image's
# tag. --insecure-policy: the host may have no containers policy, and the source
# is the local layout.
echo "build-image: to publish: skopeo --insecure-policy copy --preserve-digests" \
  "oci:$out:$tag docker://$name:$tag-${digest:7:12}" >&2
echo "$name@$digest"
