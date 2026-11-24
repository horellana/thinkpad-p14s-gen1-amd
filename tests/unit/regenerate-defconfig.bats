#!/usr/bin/env bats
# T49-T52, T54: scripts/regenerate-defconfig.sh with the make stub, plus the
# content of the real keep-modules.list.

FIXTURES=
DEFCONFIG_REL=channel/thinkpad-p14s-gen1-amd/packages/aux-files/p14s-gen1-amd.defconfig

setup() {
  load ../helpers/common
  common_setup
  use_stubs
  FIXTURES="$REPO_ROOT/tests/fixtures/regenerate"

  REPO="$TEST_ROOT/repo"
  SRC="$TEST_ROOT/src"
  SNAP="$TEST_ROOT/snap"
  mkdir -p "$SRC" "$SNAP" "$TEST_ROOT/bin"
  copy_repo_tree "$REPO" scripts/regenerate-defconfig.sh
  mkdir -p "$REPO/$(dirname "$DEFCONFIG_REL")"
  cp "$FIXTURES/keep-modules.list" "$REPO/keep-modules.list"
  cp "$FIXTURES/trim.config" "$REPO/trim.config"
  printf '# original defconfig\nCONFIG_ORIGINAL=y\n' >"$REPO/$DEFCONFIG_REL"
  cp "$FIXTURES/modprobed.db" "$TEST_ROOT/modprobed.db"
  cp "$FIXTURES/base.config" "$TEST_ROOT/base.config"

  # Test-local make wrapper: snapshots the kernel .config before each
  # target, then delegates to the shared make stub.
  cat >"$TEST_ROOT/bin/make" <<WRAP
#!/usr/bin/env bash
dir=.
args=("\$@")
for ((i = 0; i < \${#args[@]}; i++)); do
  case "\${args[i]}" in
    -C) dir=\${args[i + 1]:-.} ;;
    -C?*) dir=\${args[i]#-C} ;;
  esac
done
for a in "\$@"; do
  case "\$a" in
    localmodconfig|olddefconfig|savedefconfig)
      if [[ -f "\$dir/.config" ]]; then cp "\$dir/.config" "$SNAP/config.\$a"; fi ;;
  esac
done
exec "$REPO_ROOT/tests/stubs/make" "\$@"
WRAP
  chmod +x "$TEST_ROOT/bin/make"
  export PATH="$TEST_ROOT/bin:$PATH"
}

teardown() {
  common_teardown
}

run_regenerate() {
  run bash "$REPO/scripts/regenerate-defconfig.sh" \
    --modules "$TEST_ROOT/modprobed.db" --source "$SRC" \
    --base "$TEST_ROOT/base.config" "$@"
}

# lsmod_names: module names (first column, header excluded) of the LSMOD file.
lsmod_names() {
  awk '$1 != "" && $1 != "Module" { print $1 }' "$TEST_ROOT/make.lsmod"
}

@test "module list is the union of keep list and modprobed-db, and unused modules are left out" {
  [[ -f "$REPO/scripts/regenerate-defconfig.sh" ]]
  run_regenerate
  [[ "$status" -eq 0 ]]
  [[ -f "$TEST_ROOT/make.lsmod" ]]
  names=$(lsmod_names)
  command grep -qx exfat <<<"$names"
  command grep -qx snd_hda_intel <<<"$names"
  command grep -qx amdgpu <<<"$names"
  command grep -qx overlay <<<"$names"
  ! command grep -qx some_module_in_neither_list <<<"$names"
}

@test "base copy, localmodconfig, trim merge, olddefconfig and savedefconfig run in that order" {
  [[ -f "$REPO/scripts/regenerate-defconfig.sh" ]]
  run_regenerate
  [[ "$status" -eq 0 ]]
  loc=$(command grep -n 'localmodconfig' "$STUB_LOG" | head -n1 | cut -d: -f1)
  old=$(command grep -n 'olddefconfig' "$STUB_LOG" | head -n1 | cut -d: -f1)
  sav=$(command grep -n 'savedefconfig' "$STUB_LOG" | head -n1 | cut -d: -f1)
  [[ -n "$loc" && -n "$old" && -n "$sav" ]]
  ((loc < old))
  ((old < sav))
  # localmodconfig starts from an unmodified copy of the base config.
  cmp "$SNAP/config.localmodconfig" "$TEST_ROOT/base.config"
  # The trim fragment is merged between localmodconfig and olddefconfig,
  # and its cut overrides the base value.
  command grep -qx 'CONFIG_BASE_MARKER=y' "$SNAP/config.olddefconfig"
  command grep -qx 'CONFIG_TRIM_MARKER=y' "$SNAP/config.olddefconfig"
  ! command grep -qx 'CONFIG_DRM_I915=m' "$SNAP/config.olddefconfig"
  ! command grep -q 'CONFIG_TRIM_MARKER' "$SNAP/config.localmodconfig"
}

@test "keep list comments and blank lines are ignored" {
  [[ -f "$REPO/scripts/regenerate-defconfig.sh" ]]
  run_regenerate
  [[ "$status" -eq 0 ]]
  [[ -f "$TEST_ROOT/make.lsmod" ]]
  names=$(lsmod_names)
  ! command grep -q 'comment' <<<"$names"
  ! command grep -q '#' <<<"$names"
  ! command grep -q 'fixture' <<<"$names"
  command grep -qx exfat <<<"$names"
}

@test "hyphenated and underscored spellings of a module collapse to one underscored entry" {
  [[ -f "$REPO/scripts/regenerate-defconfig.sh" ]]
  run_regenerate
  [[ "$status" -eq 0 ]]
  [[ -f "$TEST_ROOT/make.lsmod" ]]
  names=$(lsmod_names)
  # hid-generic (keep list) and hid_generic (modprobed-db) -> one entry.
  [[ "$(command grep -cx hid_generic <<<"$names")" -eq 1 ]]
  # uvc-video (modprobed-db) is normalised too.
  command grep -qx uvc_video <<<"$names"
  ! command grep -q -- '-' <<<"$names"
  [[ "$(sort <<<"$names" | uniq -d | wc -l)" -eq 0 ]]
}

@test "a missing modprobed-db file fails and leaves the defconfig untouched" {
  [[ -f "$REPO/scripts/regenerate-defconfig.sh" ]]
  before=$(tree_checksum "$REPO")
  rm "$TEST_ROOT/modprobed.db"
  run_regenerate
  [[ "$status" -ne 0 ]]
  [[ -n "$output" ]]
  [[ "$(tree_checksum "$REPO")" == "$before" ]]
  ! command grep -q 'localmodconfig' "$STUB_LOG"
}

@test "an empty modprobed-db file fails and leaves the defconfig untouched" {
  [[ -f "$REPO/scripts/regenerate-defconfig.sh" ]]
  before=$(tree_checksum "$REPO")
  : >"$TEST_ROOT/modprobed.db"
  run_regenerate
  [[ "$status" -ne 0 ]]
  [[ -n "$output" ]]
  [[ "$(tree_checksum "$REPO")" == "$before" ]]
  ! command grep -q 'localmodconfig' "$STUB_LOG"
}

@test "a failing make fails the run and leaves the repo unchanged" {
  [[ -f "$REPO/scripts/regenerate-defconfig.sh" ]]
  before=$(tree_checksum "$REPO")
  MAKE_STUB_EXIT=2 run_regenerate
  [[ "$status" -ne 0 ]]
  [[ -n "$output" ]]
  command grep -q '^make ' "$STUB_LOG"
  [[ "$(tree_checksum "$REPO")" == "$before" ]]
  [[ -z "$(ls -A "$TMPDIR")" ]]
}

@test "a successful run replaces the repo defconfig with the savedefconfig output and leaves nothing behind" {
  [[ -f "$REPO/scripts/regenerate-defconfig.sh" ]]
  (cd "$REPO" && find . -type f | sort) >"$TEST_ROOT/files.before"
  run_regenerate
  [[ "$status" -eq 0 ]]
  [[ "$(cat "$REPO/$DEFCONFIG_REL")" == "$(printf '# make stub defconfig\nCONFIG_STUB_DEFCONFIG=y')" ]]
  # Moved, not copied: the source tree has no defconfig left over.
  [[ ! -e "$SRC/defconfig" ]]
  (cd "$REPO" && find . -type f | sort) >"$TEST_ROOT/files.after"
  diff "$TEST_ROOT/files.before" "$TEST_ROOT/files.after"
  [[ -z "$(ls -A "$TMPDIR")" ]]
}

@test "the real keep-modules.list names the dock, storage, container, virtualization and camera modules" {
  [[ -f "$REPO_ROOT/keep-modules.list" ]]
  names=$(sed -e 's/#.*//' -e 's/[[:space:]]//g' -e 's/-/_/g' "$REPO_ROOT/keep-modules.list" | command grep -v '^$')
  for m in r8152 cdc_ether uas usb_storage exfat vfat ntfs3 isofs udf overlay \
    veth br_netfilter bridge kvm_amd vfio_pci uvcvideo dm_crypt; do
    command grep -qx "$m" <<<"$names" || { echo "missing keep module: $m" >&2; return 1; }
  done
}
