#!/usr/bin/env bash
# Usage: commit-kernel-update.sh PATCH VERSION KEY_FILE OUT_BUNDLE
# Signs a kernel update with the bot's key: runs check-kernel-update.sh, commits
# exactly the tree it checked on top of HEAD, writes that one commit to
# OUT_BUNDLE and prints its id.  KEY_FILE is an armored secret key without a
# passphrase, readable by its owner only.  The key is imported into a temporary
# GnuPG home that is removed, with its agent, on exit.  No ref, index or file of
# the repository changes, and no hook runs.
set -euo pipefail
export LC_ALL=C

die() {
  echo "error: $*" >&2
  exit 1
}

(($# == 4)) || { echo "usage: ${0##*/} PATCH VERSION KEY_FILE OUT_BUNDLE" >&2; exit 2; }
patch=$1 version=$2 key=$3
out=$(realpath -m -- "$4")
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

# the bot's identity and the commit do not depend on the caller's settings
unset "${!GIT_@}"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_NO_REPLACE_OBJECTS=1
g() { git -C "$repo" -c core.hooksPath=/dev/null "$@"; }

# gpg is not reached unless the patch passes
base=$(g rev-parse --verify 'HEAD^{commit}') || die "cannot read HEAD"
checked=$("$repo/scripts/check-kernel-update.sh" "$patch" "$version") || exit
tree=${checked#tree }
[[ $tree =~ ^[0-9a-f]{40}$ ]] || die "unexpected output of the check: $checked"
[[ $(g rev-parse HEAD) == "$base" ]] || die "HEAD moved during the check"

[[ -f "$key" && -r "$key" && -s "$key" ]] || die "no key file at $key"
[[ $(stat -Lc %a -- "$key") == *00 ]] || die "$key is accessible by others"

tmp=$(mktemp -d)
# gpgconf is only ever pointed at the temporary home, never at the caller's
cleanup() {
  if [[ -d "$tmp/gnupg" ]]; then
    GNUPGHOME=$tmp/gnupg gpgconf --kill all >/dev/null 2>&1 || true
    GNUPGHOME=$tmp/gnupg gpgconf --remove-socketdir >/dev/null 2>&1 || true
  fi
  rm -rf "$tmp"
}
trap cleanup EXIT
export GNUPGHOME="$tmp/gnupg"
mkdir -m 700 "$GNUPGHOME"
# never ask for a passphrase; never sign with SHA-1
printf '%s\n' batch no-tty 'pinentry-mode loopback' 'digest-algo SHA512' >"$GNUPGHOME/gpg.conf"

# gpg's messages are dropped so that nothing of the key can be printed
gpg --import -- "$key" >/dev/null 2>&1 || die "cannot import the key"
fingerprint=$(gpg --with-colons --list-secret-keys 2>/dev/null |
  awk -F: '$1 == "sec" { sec++ } $1 == "fpr" && !fpr { fpr = $10 } END { if (sec == 1) print fpr }')
[[ -n "$fingerprint" ]] || die "the key file does not hold exactly one secret key"

name="Kernel update bot"
email="kernel-update-bot@noreply.invalid"
commit=$(GIT_AUTHOR_NAME=$name GIT_AUTHOR_EMAIL=$email \
  GIT_COMMITTER_NAME=$name GIT_COMMITTER_EMAIL=$email \
  g -c gpg.format=openpgp -c gpg.program=gpg commit-tree -S"$fingerprint" \
  -p "$base" -m "chore: update the kernel to $version" "$tree" </dev/null 2>/dev/null) ||
  die "cannot sign the commit (does the key have a passphrase?)"

# A bundle needs a ref; it is made in a scratch repository that borrows the
# objects, so the refs of this one stay as they are.
objects=$(g rev-parse --path-format=absolute --git-path objects)
git init -q --bare --template= "$tmp/repo"
echo "$objects" >"$tmp/repo/objects/info/alternates"
git -C "$tmp/repo" update-ref refs/heads/kernel-update "$commit"
git -C "$tmp/repo" bundle create -q "$out" refs/heads/kernel-update "^$base" ||
  die "cannot write $out"
echo "$commit"
