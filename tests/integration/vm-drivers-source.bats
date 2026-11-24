#!/usr/bin/env bats
# T77, T78, T79 (slow part): the real defconfig, and the real regenerate script
# with the real keep list and trim fragment, on the real kernel source. Needs
# KERNEL_SOURCE_TARBALL and the kernel toolchain (manifest-kernel.scm). Never
# compiles the kernel.

# HOME of the invoking user, captured before common_setup replaces it.
REAL_HOME=$HOME
AUX_REL=channel/thinkpad-p14s-gen1-amd/packages/aux-files
VM_OPTIONS=(VIRTIO_PCI VIRTIO_BLK VIRTIO_NET VIRTIO_CONSOLE NET_9P NET_9P_VIRTIO 9P_FS DRM_CIRRUS_QEMU)

setup() {
  load ../helpers/common
  common_setup
}

teardown() {
  common_teardown
}

# extract_source: unpack the kernel tarball once per file into SRC.
extract_source() {
  SRC="$BATS_FILE_TMPDIR/linux-src"
  if [[ ! -f "$SRC/Makefile" ]]; then
    mkdir -p "$SRC"
    tar -xf "$KERNEL_SOURCE_TARBALL" -C "$SRC" --strip-components=1
  fi
}

# expand_defconfig DEFCONFIG: olddefconfig over DEFCONFIG into $SRC/.config.
expand_defconfig() {
  cp "$1" "$SRC/.config"
  run make -C "$SRC" olddefconfig
  [[ "$status" -eq 0 ]]
}

# assert_vm_options_are_modules: the eight VM options are exactly =m in $SRC/.config.
assert_vm_options_are_modules() {
  local opt bad=()
  for opt in "${VM_OPTIONS[@]}"; do
    command grep -qx "CONFIG_${opt}=m" "$SRC/.config" || bad+=("$opt")
  done
  if ((${#bad[@]})); then
    echo "not =m in the expanded config: ${bad[*]}" >&2
    return 1
  fi
}

# bats test_tags=slow
@test "the real defconfig, expanded by olddefconfig, builds the VM drivers as modules and passes the checker" {
  require_kernel_source
  extract_source
  expand_defconfig "$REPO_ROOT/$AUX_REL/p14s-gen1-amd.defconfig"
  assert_vm_options_are_modules
  run bash "$REPO_ROOT/$AUX_REL/check-required-options.sh" \
    "$REPO_ROOT/$AUX_REL/required-options.txt" "$SRC/.config"
  echo "$output"
  [[ "$status" -eq 0 ]]
}

# bats test_tags=slow
@test "regenerating from a module list without any VM driver still builds them as modules" {
  require_kernel_source
  guix_linux_scm=$(readlink -f "$REAL_HOME/.config/guix/current/share/guile/site/3.0/gnu/packages/linux.scm" 2>/dev/null || true)
  base=$(ls "$(dirname "$guix_linux_scm")"/aux-files/linux-libre/*-x86_64.conf 2>/dev/null | sort -V | tail -n1)
  [[ -n "$base" && -f "$base" ]] || skip "no Guix <series>-x86_64.conf found"
  extract_source

  modules="$REPO_ROOT/tests/fixtures/vm-drivers/modprobed-no-vm.db"
  ! command grep -Eiq 'virtio|9p|cirrus' "$modules"

  repo="$TEST_ROOT/repo"
  copy_repo_tree "$repo"
  [[ -f "$repo/keep-modules.list" && -f "$repo/trim.config" ]]

  run bash "$repo/scripts/regenerate-defconfig.sh" --modules "$modules" --source "$SRC" --base "$base"
  echo "$output" | tail -n 20
  [[ "$status" -eq 0 ]]

  expand_defconfig "$repo/$AUX_REL/p14s-gen1-amd.defconfig"
  assert_vm_options_are_modules
}

# For each module of the package's initrd list, the CONFIG symbol is found in
# the kernel source's Makefiles: a line "obj-$(CONFIG_SYM) += name.o" (or :=)
# whose object, with hyphens and underscores equated, is the module name. Every
# module of the list sits on such a line; a module with no such line fails the
# test instead of being skipped.
# bats test_tags=slow
@test "every module of the package's initrd list is enabled as m or y in the expanded real config" {
  require_kernel_source
  extract_source
  expand_defconfig "$REPO_ROOT/$AUX_REL/p14s-gen1-amd.defconfig"

  run guix repl -L "$REPO_ROOT/channel" "$REPO_ROOT/tests/fixtures/vm-drivers/print-initrd-modules.scm"
  [[ "$status" -eq 0 ]]
  modules=$(printf '%s\n' "$output" | sed -n 's/^module: //p' | tr - _)
  [[ -n "$modules" ]]

  problems=()
  while IFS= read -r mod; do
    # "<symbol> <makefile>" pairs for this module.
    symbols=$(cd "$SRC" && find . \( -name Makefile -o -name Kbuild \) -print0 |
      xargs -0 awk -v mod="$mod" '
        match($0, /obj-\$\(CONFIG_[A-Za-z0-9_]+\)[ \t]*(\+=|:=|=)/) {
          sym = $0; sub(/^.*obj-\$\(CONFIG_/, "", sym); sub(/\).*$/, "", sym)
          rest = substr($0, RSTART + RLENGTH)
          n = split(rest, tok, /[ \t]+/)
          for (i = 1; i <= n; i++) {
            t = tok[i]
            if (t !~ /\.o$/) continue
            sub(/\.o$/, "", t); gsub(/-/, "_", t)
            if (t == mod) print sym
          }
        }')
    if [[ -z "$symbols" ]]; then
      problems+=("$mod: no CONFIG symbol found in the source Makefiles")
      continue
    fi
    enabled=no
    for sym in $symbols; do
      command grep -Eqx "CONFIG_${sym}=[my]" "$SRC/.config" && enabled=yes
    done
    [[ $enabled == yes ]] || problems+=("$mod: CONFIG_${symbols//$'\n'/ / CONFIG_} is not m or y")
  done <<<"$modules"

  if ((${#problems[@]})); then
    printf '%s\n' "${problems[@]}" >&2
    return 1
  fi
}
