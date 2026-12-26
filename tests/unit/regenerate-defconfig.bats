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
  copy_repo_tree "$REPO" scripts/regenerate-defconfig.sh scripts/modules-by-default.sh
  printf '# fixture list\n\nLISTED_DRV fixture: needed before modules can load\n' \
    >"$REPO/builtin-options.list"
  mkdir -p "$REPO/$(dirname "$DEFCONFIG_REL")"
  cp "$FIXTURES/keep-modules.list" "$REPO/keep-modules.list"
  cp "$FIXTURES/trim.config" "$REPO/trim.config"
  printf '# original defconfig\nCONFIG_ORIGINAL=y\n' >"$REPO/$DEFCONFIG_REL"
  cp "$FIXTURES/modprobed.db" "$TEST_ROOT/modprobed.db"
  cp "$FIXTURES/base.config" "$TEST_ROOT/base.config"

  # Options of the fixture kernel that can be modules.
  printf 'CONFIG_%s\n' UNLISTED_DRV LISTED_DRV TRIMMED_DRV >"$TEST_ROOT/tristate"

  # Test-local make wrapper: snapshots the kernel .config before each
  # target, then delegates to the shared make stub. yes2modconfig turns the
  # fixture's tristate options from y into m; olddefconfig does so for the
  # options named in $TEST_ROOT/module-only, which cannot be built in.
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
    localmodconfig|olddefconfig|savedefconfig|yes2modconfig)
      if [[ -f "\$dir/.config" ]]; then cp "\$dir/.config" "$SNAP/config.\$a"; fi ;;
  esac
  list=
  case "\$a" in
    yes2modconfig) list="$TEST_ROOT/tristate" ;;
    olddefconfig) list="$TEST_ROOT/module-only" ;;
  esac
  if [[ -n "\$list" && -f "\$list" && -f "\$dir/.config" ]]; then
    while read -r sym; do
      sed -i "s/^\${sym}=y\\\$/\${sym}=m/" "\$dir/.config"
    done <"\$list"
  fi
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
  # the conversion runs olddefconfig too: the one after localmodconfig is last
  old=$(command grep -n 'olddefconfig' "$STUB_LOG" | tail -n1 | cut -d: -f1)
  sav=$(command grep -n 'savedefconfig' "$STUB_LOG" | head -n1 | cut -d: -f1)
  [[ -n "$loc" && -n "$old" && -n "$sav" ]]
  ((loc < old))
  ((old < sav))
  # localmodconfig starts from the base config.
  command grep -qx 'CONFIG_BASE_MARKER=y' "$SNAP/config.localmodconfig"
  command grep -qx 'CONFIG_DRM_I915=m' "$SNAP/config.localmodconfig"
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

# ---------------------------------------------------- modules by default

# refute CMD...: fail when CMD succeeds (a bare "! CMD" does not fail a test).
refute() {
  if "$@"; then
    echo "unexpected success: $*" >&2
    return 1
  fi
}

# run_keep_unused: regenerate without a list of loaded modules.
run_keep_unused() {
  run bash "$REPO/scripts/regenerate-defconfig.sh" --keep-unused \
    --source "$SRC" --base "$TEST_ROOT/base.config" "$@"
}

# drivers_in_base: built-in drivers, and one listed driver that is a module.
drivers_in_base() {
  printf 'CONFIG_%s\n' UNLISTED_DRV=y LISTED_DRV=m TRIMMED_DRV=y >>"$TEST_ROOT/base.config"
}

@test "CM-T6 localmodconfig starts from the base with everything unlisted as a module, and the trim fragment still wins" {
  drivers_in_base
  printf 'CONFIG_TRIMMED_DRV=y\n' >>"$REPO/trim.config"
  run_regenerate
  echo "$output"
  [[ "$status" -eq 0 ]]
  cat "$SNAP/config.localmodconfig"
  command grep -qx 'CONFIG_UNLISTED_DRV=m' "$SNAP/config.localmodconfig"
  command grep -qx 'CONFIG_LISTED_DRV=y' "$SNAP/config.localmodconfig"
  command grep -qx 'CONFIG_TRIMMED_DRV=m' "$SNAP/config.localmodconfig"
  refute command grep -q 'CONFIG_TRIM_MARKER' "$SNAP/config.localmodconfig"
  # what savedefconfig sees: the fragment has the last word
  cat "$SNAP/config.savedefconfig"
  command grep -qx 'CONFIG_TRIMMED_DRV=y' "$SNAP/config.savedefconfig"
  refute command grep -qx 'CONFIG_TRIMMED_DRV=m' "$SNAP/config.savedefconfig"
  command grep -qx 'CONFIG_UNLISTED_DRV=m' "$SNAP/config.savedefconfig"
  command grep -qx 'CONFIG_LISTED_DRV=y' "$SNAP/config.savedefconfig"
}

@test "CM-T7 --keep-unused needs no module list and removes no driver" {
  drivers_in_base
  printf 'CONFIG_DRIVER_IN_NO_LIST=m\n' >>"$TEST_ROOT/base.config"
  rm "${TEST_ROOT:?}/modprobed.db"
  run_keep_unused
  echo "$output"
  [[ "$status" -eq 0 ]]
  refute command grep -q 'localmodconfig' "$STUB_LOG"
  cat "$SNAP/config.savedefconfig"
  command grep -qx 'CONFIG_DRIVER_IN_NO_LIST=m' "$SNAP/config.savedefconfig"
  command grep -qx 'CONFIG_UNLISTED_DRV=m' "$SNAP/config.savedefconfig"
  command grep -qx 'CONFIG_LISTED_DRV=y' "$SNAP/config.savedefconfig"
  command grep -qx 'CONFIG_TRIM_MARKER=y' "$SNAP/config.savedefconfig"
  [[ "$(cat "$REPO/$DEFCONFIG_REL")" == "$(printf '# make stub defconfig\nCONFIG_STUB_DEFCONFIG=y')" ]]
  [[ -z "$(ls -A "$TMPDIR")" ]]
}

@test "CM-T8 asking both to remove unused drivers and to keep them, or neither, is a usage error" {
  before=$(tree_checksum "$REPO")

  run_regenerate --keep-unused
  echo "$output"
  [[ "$status" -eq 2 ]]
  command grep -qi 'usage' <<<"$output"

  run bash "$REPO/scripts/regenerate-defconfig.sh" --source "$SRC" \
    --base "$TEST_ROOT/base.config"
  echo "$output"
  [[ "$status" -eq 2 ]]
  command grep -qi 'usage' <<<"$output"

  refute command grep -q '^make ' "$STUB_LOG"
  [[ "$(tree_checksum "$REPO")" == "$before" ]]

  # control: --keep-unused alone is accepted
  run_keep_unused
  echo "$output"
  [[ "$status" -eq 0 ]]
}

@test "CM-T9 a malformed list or a listed option that cannot be built in stops before the defconfig changes" {
  drivers_in_base

  printf 'LISTED_DRV\n' >"$REPO/builtin-options.list"
  before=$(tree_checksum "$REPO")
  run_regenerate
  echo "$output"
  [[ "$status" -ne 0 ]]
  command grep -q 'LISTED_DRV\|builtin-options\.list' <<<"$output"
  [[ "$(tree_checksum "$REPO")" == "$before" ]]
  [[ -z "$(ls -A "$TMPDIR")" ]]
  refute command grep -q 'localmodconfig' "$STUB_LOG"

  printf 'LISTED_DRV fixture reason\n' >"$REPO/builtin-options.list"
  printf 'CONFIG_LISTED_DRV\n' >"$TEST_ROOT/module-only"
  before=$(tree_checksum "$REPO")
  : >"$STUB_LOG"
  run_regenerate
  echo "$output"
  [[ "$status" -ne 0 ]]
  command grep -q 'LISTED_DRV' <<<"$output"
  [[ "$(tree_checksum "$REPO")" == "$before" ]]
  [[ -z "$(ls -A "$TMPDIR")" ]]
  refute command grep -q 'localmodconfig' "$STUB_LOG"
}
