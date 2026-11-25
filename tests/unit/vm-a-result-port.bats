#!/usr/bin/env bats
# The guest side of the result port (T147, T148): /init sends the output of the
# guest checks to /dev/ttyS1 and the kernel provides a second 8250 UART.
#
# T147 runs scripts/vm/init.in as a shell script with the mounts, the PATH
# export, the modprobe path write and the poweroff dropped, /dev/console and
# /dev/ttyS1 redirected to files and the guest checks replaced by a script that
# prints one protocol line on stdout and one diagnostic on stderr.

bats_require_minimum_version 1.5.0

DEFCONFIG="channel/thinkpad-p14s-gen1-amd/packages/aux-files/p14s-gen1-amd.defconfig"

setup() {
  load ../helpers/common
  common_setup
}

teardown() {
  common_teardown
}

# T147
@test "/init sends the stdout of the guest checks to /dev/ttyS1 and leaves their stderr on the console" {
  local fake="$TEST_ROOT/guest-checks.sh" init="$TEST_ROOT/init.sh"
  printf 'echo "VMTEST PASS fake-check"\necho "diagnostic-on-stderr" >&2\n' >"$fake"
  : >"$TEST_ROOT/console"
  sed -e '/^export /d' -e '/^mount /d' -e '/^poweroff/d' -e '/proc\/sys\/kernel\/modprobe/d' \
    -e "s#/dev/ttyS1#$TEST_ROOT/ttyS1#g" -e "s#/dev/console#$TEST_ROOT/console#g" \
    -e "s#/vmtest/guest-checks.sh#$fake#g" "$REPO_ROOT/scripts/vm/init.in" >"$init"
  run sh "$init"
  echo "output: $output"
  [[ -f "$TEST_ROOT/ttyS1" ]]
  [[ "$(cat "$TEST_ROOT/ttyS1")" == "VMTEST PASS fake-check" ]]
  [[ "$(cat "$TEST_ROOT/console")" == "diagnostic-on-stderr" ]]
}

# T148
@test "the defconfig builds the 8250 serial driver in and provides at least two runtime UARTS" {
  command grep -qx 'CONFIG_SERIAL_8250=y' "$REPO_ROOT/$DEFCONFIG"
  local n
  n=$(sed -n 's/^CONFIG_SERIAL_8250_RUNTIME_UARTS=\([0-9][0-9]*\)$/\1/p' "$REPO_ROOT/$DEFCONFIG")
  [[ "$n" =~ ^[0-9]+$ ]]
  [[ "$n" -ge 2 ]]
}
