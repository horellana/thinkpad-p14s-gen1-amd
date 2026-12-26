# shellcheck shell=bash
# Fixture builders for the update-linux tests. Load after helpers/common:
#   load ../helpers/common
#   load ../fixtures/update-linux/lib
# Everything is built at test time inside $TEST_ROOT.
#
# Layout per test:
#   $UL_REPO     temp copy of the repo (scripts/ only) + fixture linux.scm/defconfig
#   $UL_WORK     fixture workspace (releases.json, mirror, pristine copy of repo)
#   $UL_MIRROR   <mirror>/v<major>.x/linux-<ver>.tar.xz|.tar.sign
#   $UL_SIGN_HOME   GnuPG home whose key signs the tarballs
#   $UL_KEYRING     binary keyring the script is told to trust

UL_FIXTURE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/stubs/lib.bash
. "$UL_FIXTURE_DIR/../../stubs/lib.bash"

UL_OLD_HASH=0000000000000000000000000000000000000000000000000000
UL_PKG_DIR=channel/thinkpad-p14s-gen1-amd/packages

# ul_make_keys: one trusted key (A) and one "ambient only" key (B), in
# $BATS_FILE_TMPDIR. Call from setup_file.
ul_make_keys() {
  make_test_key "$BATS_FILE_TMPDIR/keyA" "Fixture Kernel Signer <a@example.invalid>"
  make_test_key "$BATS_FILE_TMPDIR/keyB" "Fixture Ambient Signer <b@example.invalid>"
  export_keyring "$BATS_FILE_TMPDIR/keyA" "$BATS_FILE_TMPDIR/keyA.gpg"
}

ul_kill_agents() {
  local home
  for home in "$BATS_FILE_TMPDIR/keyA" "$BATS_FILE_TMPDIR/keyB"; do
    GNUPGHOME="$home" gpgconf --kill all >/dev/null 2>&1 || true
  done
}

# ul_setup: call after common_setup. Puts the fixture bin (curl, make) then the
# shared stubs (guix, git) first on PATH, and exports the script's overrides.
ul_setup() {
  UL_WORK="$TEST_ROOT/work"
  UL_MIRROR="$UL_WORK/mirror"
  UL_REPO="$TEST_ROOT/repo"
  UL_SIGN_HOME="$BATS_FILE_TMPDIR/keyA"
  UL_KEYRING="$BATS_FILE_TMPDIR/keyA.gpg"
  UL_SCM="$UL_REPO/$UL_PKG_DIR/linux.scm"
  UL_DEFCONFIG="$UL_REPO/$UL_PKG_DIR/aux-files/p14s-gen1-amd.defconfig"
  mkdir -p "$UL_WORK" "$UL_MIRROR"

  REAL_CURL="$(command -v curl)"
  export REAL_CURL
  export STUB_LOG="$TEST_ROOT/stub.log"
  : >"$STUB_LOG"
  export PATH="$UL_FIXTURE_DIR/bin:$REPO_ROOT/tests/stubs:$PATH"

  export UPDATE_LINUX_RELEASES_URL="file://$UL_WORK/releases.json"
  export UPDATE_LINUX_MIRROR="file://$UL_MIRROR"
  export UPDATE_LINUX_KEYRING="$UL_KEYRING"
}

# ul_write_scm VERSION [HASH]: fixture linux.scm in the temp repo.
ul_write_scm() {
  sed -e "s/@VERSION@/$1/" -e "s/@HASH@/${2:-$UL_OLD_HASH}/" \
    "$UL_FIXTURE_DIR/linux.scm.in" >"$UL_SCM"
}

# ul_make_repo PKG_VERSION: temp repo with the script under test (when it
# exists), the fixture linux.scm and the fixture defconfig. A pristine copy is
# kept in $UL_WORK/repo.before for ul_changed_files.
ul_make_repo() {
  copy_repo_tree "$UL_REPO" scripts
  mkdir -p "$UL_REPO/$UL_PKG_DIR/aux-files"
  ul_write_scm "$1"
  cp "$UL_FIXTURE_DIR/p14s-gen1-amd.defconfig" "$UL_DEFCONFIG"
  printf 'FIXTURE_EXISTING_A fixture: needed before modules can load\n' \
    >"$UL_REPO/builtin-options.list"
  # the package's current version is published too (older series symbol set:
  # only the default symbol that exists in every series)
  UL_SYMBOLS='CONFIG_DEFAULT_BAR=y' UL_FAIL_OLDDEFCONFIG='' ul_make_release "$1"
  rm -rf "$UL_WORK/repo.before"
  cp -a "$UL_REPO" "$UL_WORK/repo.before"
}

# ul_write_releases VERSION: releases.json in kernel.org's shape.
ul_write_releases() {
  jq -n --arg v "$1" \
    '{latest_stable: {version: $v}, releases: [{moniker: "stable", version: $v}]}' \
    >"$UL_WORK/releases.json"
}

# ul_write_releases_raw TEXT: releases.json with arbitrary content.
ul_write_releases_raw() {
  printf '%s\n' "$1" >"$UL_WORK/releases.json"
}

# ul_make_release VERSION: tiny linux-VERSION/ tree, .tar signed (signature
# over the uncompressed tar, as kernel.org does), then .tar.xz, both put in the
# mirror. UL_FAIL_OLDDEFCONFIG=1 makes `make olddefconfig` fail in that tree.
# UL_SYMBOLS (default: CONFIG_DEFAULT_BAR=y CONFIG_NEW_SYMBOL_FOO=y) is the
# tree's symbol set, written to its SYMBOLS file for the fake make.
# UL_MODULAR and UL_UNKNOWN (space-separated options, default none) write the
# tree's MODULAR and UNKNOWN files.
ul_make_release() {
  local ver=$1 major dir tar
  major=${ver%%.*}
  dir="$UL_WORK/build-$ver/linux-$ver"
  tar="$UL_WORK/build-$ver/linux-$ver.tar"
  mkdir -p "$dir" "$UL_MIRROR/v$major.x"
  printf '# fixture kernel %s\n' "$ver" >"$dir/Makefile"
  printf 'VERSION = %s\n' "$ver" >"$dir/Kconfig"
  # shellcheck disable=SC2086 # word splitting of the symbol list is intended
  printf '%s\n' ${UL_SYMBOLS-CONFIG_DEFAULT_BAR=y CONFIG_NEW_SYMBOL_FOO=y} >"$dir/SYMBOLS"
  if [[ "${UL_FAIL_OLDDEFCONFIG:-}" == 1 ]]; then
    : >"$dir/FAIL_OLDDEFCONFIG"
  fi
  # shellcheck disable=SC2086 # word splitting of the symbol lists is intended
  if [[ -n "${UL_MODULAR:-}" ]]; then printf '%s\n' $UL_MODULAR >"$dir/MODULAR"; fi
  # shellcheck disable=SC2086
  if [[ -n "${UL_UNKNOWN:-}" ]]; then printf '%s\n' $UL_UNKNOWN >"$dir/UNKNOWN"; fi
  (cd "$UL_WORK/build-$ver" && tar --sort=name --mtime=@0 --owner=0 --group=0 \
    --numeric-owner -cf "$tar" "linux-$ver")
  sign_detached "$UL_SIGN_HOME" "$tar" "$UL_MIRROR/v$major.x/linux-$ver.tar.sign"
  xz -c "$tar" >"$UL_MIRROR/v$major.x/linux-$ver.tar.xz"
}

# ul_mirror_file VERSION EXT: path of linux-VERSION.EXT in the mirror.
ul_mirror_file() {
  printf '%s/v%s.x/linux-%s.%s\n' "$UL_MIRROR" "${1%%.*}" "$1" "$2"
}

# ul_tamper_release VERSION: change the mirrored .tar.xz after it was signed.
ul_tamper_release() {
  local xz t
  xz=$(ul_mirror_file "$1" tar.xz)
  t="$UL_WORK/tamper.tar"
  xz -dc "$xz" >"$t"
  printf 'tampered' >>"$t"
  xz -c "$t" >"$xz"
}

# ul_expected_hash VERSION: nix-base32 of the sha256 of the mirrored .tar.xz.
ul_expected_hash() {
  stub_nix_base32_sha256 "$(ul_mirror_file "$1" tar.xz)"
}

ul_scm_version() { sed -n 's/^(define %linux-version "\(.*\)")$/\1/p' "$UL_SCM"; }
ul_scm_hash() { sed -n 's/^(define %linux-hash "\(.*\)")$/\1/p' "$UL_SCM"; }

# ul_changed_files: paths (relative to the repo) of files in $UL_REPO that are
# new or differ from the pristine copy, one per line, sorted.
ul_changed_files() {
  diff <(cd "$UL_WORK/repo.before" && find . -type f -print0 | sort -z | xargs -0 -r sha256sum) \
    <(cd "$UL_REPO" && find . -type f -print0 | sort -z | xargs -0 -r sha256sum) |
    sed -n 's/^> [0-9a-f]*  \.\///p' | sort
}

# ul_run ARGS...: run the script under test from the temp repo. Sets $status,
# $output (stdout) and $stderr; $UL_ALL holds both.
ul_run() {
  if [[ ! -f "$UL_REPO/scripts/update-linux.sh" ]]; then
    echo "scripts/update-linux.sh does not exist yet" >&2
    return 1
  fi
  run --separate-stderr bash "$UL_REPO/scripts/update-linux.sh" "$@"
  UL_ALL="$output"$'\n'"$stderr"
}
