# shellcheck shell=bash
# status, output and stderr come from bats "run"; the variables are used by the
# tests and the wrappers.
# shellcheck disable=SC2034,SC2154
# Fixtures for tests/integration/reuse-kernel.bats. Load after
# tests/helpers/common and tests/fixtures/substitute-site/common.bash and
# integration.bash (for ss_serve, ss_teardown, ss_assert_ok). Nothing under
# /etc/guix is read or changed.

RK_FIXTURES="$REPO_ROOT/tests/fixtures/reuse-kernel"

# rk_int_setup: call after common_setup.
rk_int_setup() {
  SS_SERVERS=()
  RK_REC="$TEST_ROOT/record"
  RK_CONF="$TEST_ROOT/guix-config"
  mkdir -p "$RK_REC" "$RK_CONF"
  : >"$RK_REC/calls"
  RK_REAL_GUIX=$(command -v guix)
  export RK_REC RK_CONF RK_REAL_GUIX
  unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY
}

# rk_add_item NAME VERSION_NAME: add a small tree, kept in TEST_ROOT/NAME, to
# the store as VERSION_NAME and print the item. Its content is fixed, so reruns
# add nothing new to the store.
rk_add_item() {
  local tree="$TEST_ROOT/$1"
  mkdir -p "$tree/bin" "$tree/lib"
  echo "reuse-kernel $1 image" >"$tree/bzImage"
  echo "reuse-kernel $1 module" >"$tree/lib/module.ko"
  printf '#!/bin/sh\necho reuse-kernel\n' >"$tree/bin/tool"
  chmod 755 "$tree/bin/tool"
  ln -s ../bzImage "$tree/bin/image"
  cat >"$TEST_ROOT/add-item.scm" <<'SCM'
(use-modules (guix store))
(with-store store
  (display (add-to-store store (cadr (command-line))
                         #t "sha256" (caddr (command-line)))))
SCM
  timeout -k 10 300 guix repl -- "$TEST_ROOT/add-item.scm" "$2" "$tree"
}

# rk_export ITEM DIR: export ITEM with the real script.
rk_export() {
  run --separate-stderr timeout -k 10 300 \
    bash "$REPO_ROOT/scripts/export-kernel.sh" "$2" "$1" </dev/null
  ss_assert_ok
  # The description names the system's Guix, which need not be the pinned one:
  # it is the one the site script is told to accept besides it.
  SUBSTITUTE_GUIX_COMMIT=$(jq -r .guix_commit "$2/kernel.json")
  export SUBSTITUTE_GUIX_COMMIT
}

# rk_stored DIR ITEM: offer DIR to reuse-kernel.sh, as if the checkout's kernel
# were ITEM, with sudo and guix replaced by the wrappers in int-bin.
rk_stored() {
  [[ -f "$REPO_ROOT/scripts/reuse-kernel.sh" ]] || {
    echo "scripts/reuse-kernel.sh does not exist" >&2
    return 1
  }
  mkdir -p "$TEST_ROOT/cwd"
  cd "$TEST_ROOT/cwd" || return 1
  # A umask that would not by itself make the key files private.
  local mask
  mask=$(umask)
  umask 022
  run --separate-stderr env -u SUBSTITUTE_PUBLIC_KEY -u SUBSTITUTE_CONFIRMED_HASH \
    PATH="$RK_FIXTURES/int-bin:$PATH" SUBSTITUTE_EXPECTED_PATH="$2" \
    timeout -k 10 600 bash "$REPO_ROOT/scripts/reuse-kernel.sh" stored "$1" </dev/null
  umask "$mask"
  echo "stdout: $output"
  echo "stderr: $stderr"
  echo "calls:"
  cat "$RK_REC/calls"
}

# rk_absent_path: a store path that nobody has, different every time, so that no
# cached answer of an earlier run can stand in for a request.
rk_absent_path() {
  local alphabet=0123456789abcdfghijklmnpqrsvwxyz hash='' i
  for ((i = 0; i < 32; i++)); do
    hash+=${alphabet:$((SRANDOM % 32)):1}
  done
  printf '/gnu/store/%s-reuse-kernel-absent-0\n' "$hash"
}

# rk_listen_addresses PORT TABLE...: the local addresses, as written in
# /proc/net/tcp and tcp6, of the sockets that listen on PORT.
rk_listen_addresses() {
  local port
  printf -v port '%04X' "$1"
  shift
  awk -v port="$port" 'FNR > 1 && $4 == "0A" {
    split($2, address, ":")
    if (toupper(address[2]) == port) print address[1]
  }' "$@"
}
