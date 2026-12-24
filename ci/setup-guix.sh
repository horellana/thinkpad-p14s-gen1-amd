#!/usr/bin/env bash
# Installs Guix on a runner from a prebuilt image and starts its daemon.
# The image holds the Guix of ci/channels.lock, so a job neither depends on the
# Guix download servers nor runs "guix pull" (see docs/ci.md).
#
# Pulls the image named by digest in ci/image.lock (at most 3 attempts),
# extracts its store, Guix database and checkout cache, creates the build users,
# authorizes the substitute keys, starts guix-daemon and checks that the image's
# Guix is at the commit of ci/channels.lock. It links that Guix to
# ~/.config/guix/current and, last, puts it on $GITHUB_PATH and appends
# SSL_CERT_DIR, SSL_CERT_FILE and GIT_SSL_CAINFO to $GITHUB_ENV, pointing at the
# host CA certificates in $CI_GUIX_CERT_DIR (default /etc/ssl/certs): without
# such variables Guix's own git may find no CA certificates.
#
# Environment: CI_GUIX_IMAGE_LOCK, CI_GUIX_ROOT (default /; where the image is
# extracted), CI_GUIX_PULL_TIMEOUT (seconds per pull, default 300),
# CI_GUIX_CERT_DIR, GITHUB_PATH, GITHUB_ENV. Nothing is written into the
# repository.
set -euo pipefail

die() {
  echo "setup-guix: $*" >&2
  exit 1
}

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
lock=${CI_GUIX_IMAGE_LOCK:-$repo/ci/image.lock}
channels=$repo/ci/channels.lock
root=${CI_GUIX_ROOT:-/}
root=${root%/}
pull_timeout=${CI_GUIX_PULL_TIMEOUT:-300}
cert_dir=${CI_GUIX_CERT_DIR:-/etc/ssl/certs}
cert_bundle=$cert_dir/ca-certificates.crt

github_path=${GITHUB_PATH:-}
[[ -n "$github_path" ]] || die "GITHUB_PATH is not set"
github_env=${GITHUB_ENV:-}
[[ -n "$github_env" ]] || die "GITHUB_ENV is not set"
[[ -s "$cert_bundle" ]] || die "missing or empty CA bundle $cert_bundle"
[[ -f "$channels" ]] || die "missing channels file $channels"
[[ -f "$lock" ]] || die "missing image lock $lock"
image=$(<"$lock")
[[ "$image" =~ ^docker\.io/[a-z0-9._/-]+@sha256:[0-9a-f]{64}$ ]] ||
  die "$lock is not one docker.io/<name>@sha256:<digest> reference"
expected=$(sed -nE 's/.*\(commit "([0-9a-f]{40})"\).*/\1/p' "$channels")
[[ -n "$expected" ]] || die "$channels pins no commit"

for attempt in 1 2 3; do
  status=0
  timeout -k 30 "$pull_timeout" docker pull -q "$image" || status=$?
  ((status != 0)) || break
  echo "setup-guix: docker pull attempt $attempt exited with status $status" >&2
  ((attempt < 3)) || die "cannot pull $image after 3 attempts"
  sleep $((15 * 2 ** (attempt - 1) + RANDOM % 16))
done

# Only these members: the rest of the image must not overwrite the host's files.
# No --exclude, whose patterns would also match directories inside the store.
container=$(docker create "$image" /none)
docker export "$container" | sudo tar -x -p -C "${root:-/}" gnu var/guix guix-ci
docker rm "$container" >/dev/null
docker rmi "$image" >/dev/null

sudo groupadd --system guixbuild
groups=guixbuild
if getent group kvm >/dev/null 2>&1; then
  groups+=,kvm
fi
nologin=$(command -v nologin)
for i in $(seq -w 1 10); do
  sudo useradd --system -g guixbuild -G "$groups" -d /var/empty -s "$nologin" \
    -c "Guix build user $i" "guixbuilder$i"
done
sudo chgrp guixbuild "$root/gnu/store"
sudo chmod 1775 "$root/gnu/store"

profile=$root/var/guix/profiles/per-user/root/guix-profile
for server in bordeaux ci; do
  key=$(<"$profile/share/guix/$server.guix.gnu.org.pub")
  sudo "$profile/bin/guix" archive --authorize <<<"$key"
done
sudo systemd-run --unit=guix-daemon --setenv=GUIX_LOCPATH= \
  "$profile/bin/guix-daemon" --build-users-group=guixbuild \
  --substitute-urls="https://bordeaux.guix.gnu.org https://ci.guix.gnu.org"

socket=$root/var/guix/daemon-socket/socket
polls=0
until [[ -e "$socket" ]]; do
  ((++polls <= 30)) || die "guix-daemon did not create its socket $socket"
  sleep 1
done

mkdir -p "$HOME/.cache/guix" "$HOME/.config/guix"
sudo mv -T "$root/guix-ci/cache/guix/checkouts-v2" "$HOME/.cache/guix/checkouts-v2"
sudo chown -R "$(id -u):$(id -g)" "$HOME/.cache/guix"
# Guix deletes checkouts whose modification time is over 90 days old; the
# image has a fixed old one.
touch "$HOME"/.cache/guix/checkouts-v2/*/
ln -sfn "$profile" "$HOME/.config/guix/current"

described=$("$profile/bin/guix" describe --profile="$profile" -f json)
actual=$(jq -r '.[] | select(.name == "guix") | .commit' <<<"$described")
[[ "$actual" == "$expected" ]] ||
  die "the image holds Guix ${actual:-unknown}, but $channels pins $expected"

echo "$profile/bin" >>"$github_path"
{
  echo "SSL_CERT_DIR=$cert_dir"
  echo "SSL_CERT_FILE=$cert_bundle"
  echo "GIT_SSL_CAINFO=$cert_bundle"
} >>"$github_env"
