# shellcheck shell=bash
# Fixture repository and patches for check-kernel-update.sh and
# commit-kernel-update.sh. Load after helpers/common:
#   load ../helpers/common
#   load ../fixtures/kernel-update/patches/lib
#
#   $KP_REPO     throwaway repository with the scripts under test in scripts/
#   $KP_SCRATCH  clone in which a change is made before it is turned into a patch
#   $KP_TREE     tree of the last change turned into a patch
# The scripts run from $KP_REPO/scripts with $KP_REPO as working directory.
# Nothing is removed: each repository and clone gets a fresh directory under
# $TEST_ROOT.

KP_FIXTURE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

KP_PKG=channel/thinkpad-p14s-gen1-amd/packages
KP_SCM=$KP_PKG/linux.scm
KP_DEFCONFIG=$KP_PKG/aux-files/p14s-gen1-amd.defconfig
# Guix base32, 52 characters (no e, o, t or u)
KP_OLD_HASH=0pn6rzv3zjjn0fy9n7lw9n3z7mrsddk5qkhk7ql73fgk80nv44w1
KP_NEW_HASH=1m3bnsxz6rc3v4kq9y2lhj8cw0aifd5g7p1xw4zq8r2nk6md9vbs

kp_git() { # DIR ARGS...
  local dir=${1:?}
  shift
  git -C "$dir" -c user.name=fixture -c user.email=fixture@example.invalid \
    -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"
}

kp_signature() { # VERSION: an armored blob standing for kernel.org's signature
  printf -- '-----BEGIN PGP SIGNATURE-----\n\nfixture-signature-of-%s\n-----END PGP SIGNATURE-----\n' "$1"
}

kp_scm() { # VERSION HASH
  sed -e "s/@VERSION@/$1/" -e "s/@HASH@/$2/" "$KP_FIXTURE_DIR/base/linux.scm.in"
}

# kp_make_repo [VERSION]: repository whose HEAD packages VERSION.
kp_make_repo() {
  local version=${1:-7.3.11}
  export GIT_CONFIG_NOSYSTEM=1
  KP_REPO=$(mktemp -d "${TEST_ROOT:?}/repo.XXXXXX")
  mkdir -p "$KP_REPO/$KP_PKG/aux-files" "$KP_REPO/keys/signatures" \
    "$KP_REPO/.github/workflows" "$KP_REPO/ci"
  cp -a "$REPO_ROOT/scripts" "$KP_REPO/scripts"
  kp_scm "$version" "$KP_OLD_HASH" >"$KP_REPO/$KP_SCM"
  cp "$KP_FIXTURE_DIR/base/p14s-gen1-amd.defconfig" "$KP_REPO/$KP_DEFCONFIG"
  printf 'CONFIG_BLK_DEV_NVME\n' >"$KP_REPO/$KP_PKG/aux-files/required-options.txt"
  printf '(authorizations (version 0) ())\n' >"$KP_REPO/.guix-authorizations"
  printf '(channel (version 0) (directory "channel"))\n' >"$KP_REPO/.guix-channel"
  printf 'name: ci\non: push\njobs: {}\n' >"$KP_REPO/.github/workflows/ci.yml"
  : >"$KP_REPO/ci/skipped-kernel-versions.txt"
  kp_signature 7.3.6 >"$KP_REPO/keys/signatures/linux-7.3.6.tar.sign"
  kp_signature "$version" >"$KP_REPO/keys/signatures/linux-$version.tar.sign"
  kp_git "$KP_REPO" init -q -b master
  kp_git "$KP_REPO" add -A
  kp_git "$KP_REPO" commit -q -m base
}

# kp_begin: fresh clone of the repository to make a change in.
kp_begin() {
  KP_SCRATCH=$(mktemp -d "${TEST_ROOT:?}/scratch.XXXXXX")
  git clone -q "$KP_REPO" "$KP_SCRATCH"
}

# kp_bump VERSION [HASH]: what a correct update does to linux.scm and keys/.
kp_bump() {
  sed -i -e "s/^(define %linux-version \"[^\"]*\")\$/(define %linux-version \"$1\")/" \
    -e "s/^(define %linux-hash \"[^\"]*\")\$/(define %linux-hash \"${2-$KP_NEW_HASH}\")/" \
    "$KP_SCRATCH/$KP_SCM"
  kp_signature "$1" >"$KP_SCRATCH/keys/signatures/linux-$1.tar.sign"
}

kp_change_defconfig() {
  sed -i -e '/^CONFIG_VME_BUS=/d' "$KP_SCRATCH/$KP_DEFCONFIG"
  printf 'CONFIG_NEW_SYMBOL=m\nCONFIG_NEW_ON=y\nCONFIG_NEW_NUMBER=64\n# CONFIG_NEW_OFF is not set\n' \
    >>"$KP_SCRATCH/$KP_DEFCONFIG"
}

kp_stage() {
  kp_git "$KP_SCRATCH" add -A
}

# kp_emit NAME: write what is staged to $TEST_ROOT/NAME.patch and set KP_TREE.
# shellcheck disable=SC2034 # KP_TREE is read by the tests
kp_emit() {
  kp_git "$KP_SCRATCH" diff --cached --binary HEAD >"$TEST_ROOT/$1.patch"
  KP_TREE=$(kp_git "$KP_SCRATCH" write-tree)
}

kp_end() { # NAME
  kp_stage
  kp_emit "$1"
}

# kp_valid NAME VERSION: patch of a correct update to VERSION.
kp_valid() {
  kp_begin
  kp_bump "$2"
  kp_end "$1"
}

# kp_state: everything of the repository that a script must leave alone.
kp_state() {
  (
    cd "${KP_REPO:?}" || exit 1
    git rev-parse HEAD
    git symbolic-ref HEAD
    git for-each-ref
    git ls-files --stage
    sha256sum .git/config
    find . -path ./.git -prune -o -printf '%p %y %m\n' | sort
    find . -path ./.git -prune -o -type f -print0 | sort -z | xargs -0 -r sha256sum
    find .git/hooks -type f -print0 | sort -z | xargs -0 -r sha256sum
  )
}
