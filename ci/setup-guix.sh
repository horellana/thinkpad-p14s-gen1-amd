#!/usr/bin/env bash
# Installs the pinned Guix binary release and pulls the pinned channels.
#
# Reads ci/guix-install.lock (KEY=value lines) and ci/guix-release-keys.asc.
# Downloads the binary tarball and its signature from $CI_GUIX_MIRROR
# (default https://ftp.gnu.org/gnu/guix), checks the SHA-256 sums of the
# tarball and of the vendored installer ci/vendor/guix-install.sh and the
# tarball signature (the signing key must be one of the three pinned
# fingerprints), runs the installer with the tarball, then runs "guix pull"
# with ci/channels.lock into a profile under $RUNNER_TEMP and puts that profile
# first on $GITHUB_PATH. It also appends SSL_CERT_DIR, SSL_CERT_FILE and
# GIT_SSL_CAINFO to $GITHUB_ENV, pointing at the host CA certificates in
# $CI_GUIX_CERT_DIR (default /etc/ssl/certs): without such
# variables the pulled Guix's own git may find no CA certificates and fail to
# clone guix.git in later steps (see docs/ci.md).
#
# Environment: CI_GUIX_LOCK, CI_GUIX_KEYS, CI_GUIX_INSTALLER, CI_GUIX_MIRROR,
# CI_GUIX_CERT_DIR, RUNNER_TEMP (or TMPDIR), GITHUB_PATH, GITHUB_ENV. Nothing is
# written into the repository.
set -euo pipefail

die() {
  echo "setup-guix: $*" >&2
  exit 1
}

repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
lock=${CI_GUIX_LOCK:-$repo/ci/guix-install.lock}
keys=${CI_GUIX_KEYS:-$repo/ci/guix-release-keys.asc}
installer=${CI_GUIX_INSTALLER:-$repo/ci/vendor/guix-install.sh}
channels=$repo/ci/channels.lock
mirror=${CI_GUIX_MIRROR:-https://ftp.gnu.org/gnu/guix}
mirror=${mirror%/}
cert_dir=${CI_GUIX_CERT_DIR:-/etc/ssl/certs}
cert_bundle=$cert_dir/ca-certificates.crt

[[ -f "$lock" ]] || die "missing lock file $lock"
[[ -f "$keys" ]] || die "missing key file $keys"
[[ -f "$installer" ]] || die "missing installer $installer"
[[ -f "$channels" ]] || die "missing channels file $channels"
github_path=${GITHUB_PATH:-}
[[ -n "$github_path" ]] || die "GITHUB_PATH is not set"
github_env=${GITHUB_ENV:-}
[[ -n "$github_env" ]] || die "GITHUB_ENV is not set"
[[ -s "$cert_bundle" ]] || die "missing or empty CA bundle $cert_bundle"

# lock_value KEY: value of KEY=value in the lock (surrounding quotes stripped);
# fails naming the key when it is missing or empty.
lock_value() {
  local v
  v=$(sed -n "s/^$1=//p" "$lock" | head -n 1)
  v=${v#\"}
  v=${v%\"}
  [[ -n "$v" ]] || die "$lock has no $1"
  printf '%s\n' "$v"
}

tarball=$(lock_value GUIX_TARBALL)
tarball_sha256=$(lock_value GUIX_TARBALL_SHA256)
installer_sha256=$(lock_value GUIX_INSTALLER_SHA256)
lock_value GUIX_INSTALLER_COMMIT >/dev/null
pinned=()
for n in 1 2 3; do
  pinned+=("$(lock_value "GUIX_KEY_FINGERPRINT_$n" | tr '[:lower:]' '[:upper:]')")
done

base=${RUNNER_TEMP:-${TMPDIR:-/tmp}}
work=$(mktemp -d "$base/guix-setup.XXXXXX")
export GNUPGHOME="$work/gnupg"
mkdir -m 700 "$GNUPGHOME"
trap 'gpgconf --kill all >/dev/null 2>&1 || true; rm -rf "$work"' EXIT

# fetch URL FILE: timed download; errors name the URL.
fetch() {
  curl --fail --silent --show-error --location --max-time 600 \
    --output "$2" "$1" || die "download failed: $1"
}

# check_sha256 FILE EXPECTED NAME
check_sha256() {
  local got
  got=$(sha256sum "$1")
  got=${got%% *}
  [[ "$got" == "${2,,}" ]] ||
    die "SHA-256 mismatch for $3: expected $2, got $got"
}

check_sha256 "$installer" "$installer_sha256" "$installer"

fetch "$mirror/$tarball" "$work/$tarball"
fetch "$mirror/$tarball.sig" "$work/$tarball.sig"

check_sha256 "$work/$tarball" "$tarball_sha256" "$tarball"

gpg --batch --quiet --import "$keys" 2>/dev/null || die "cannot import $keys"
status=$(gpg --batch --status-fd 1 --verify "$work/$tarball.sig" "$work/$tarball" 2>/dev/null || true)
validsig=$(printf '%s\n' "$status" | command grep '^\[GNUPG:\] VALIDSIG ' | head -n 1 || true)
if [[ -z "$validsig" ]]; then
  # A key missing from the pinned key file is the unpinned case.
  nokey=$(printf '%s\n' "$status" | command grep '^\[GNUPG:\] NO_PUBKEY ' | head -n 1 || true)
  [[ -z "$nokey" ]] || die "signing key ${nokey##* } of $tarball is not pinned"
  die "no valid signature for $tarball"
fi
read -ra fields <<<"$validsig"
primary=${fields[11]:-}
ok=0
for f in "${pinned[@]}"; do
  [[ "$primary" == "$f" ]] && ok=1
done
((ok)) || die "signing key ${primary:-unknown} of $tarball is not pinned"

# The installer asks three questions; answer them with the defaults.
# "yes" gets SIGPIPE when the installer stops reading.
export GUIX_BINARY_FILE_NAME="$work/$tarball"
yes '' | sudo -E bash "$installer" || [[ "${PIPESTATUS[1]}" -eq 0 ]] ||
  die "the Guix installer failed"

profile=$base/guix-profile/guix
mkdir -p "$(dirname "$profile")"
guix pull --channels="$channels" --profile="$profile"
guix describe --profile="$profile"
echo "$profile/bin" >>"$github_path"
{
  echo "SSL_CERT_DIR=$cert_dir"
  echo "SSL_CERT_FILE=$cert_bundle"
  echo "GIT_SSL_CAINFO=$cert_bundle"
} >>"$github_env"
