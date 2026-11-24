# shellcheck shell=sh
# Shared body of the guest tool stubs in tests/stubs/guest/ (POSIX sh).
#
# guest_stub NAME ARGS...   behaves like tool NAME. Controls, per tool, from
# the environment (<T> is NAME upper-cased, "." and "-" turned into "_",
# e.g. mkfs.ext4 -> MKFS_EXT4):
#   GSTUB_LOG                 file; every call appends "NAME ARG ARG ..."
#   GSTUB_DIR                 directory for hang pid files (hang-NAME.pid)
#   GSTUB_<T>_MODE            ok (default) | fail | hang
#   GSTUB_<T>_FAIL_MATCH      ERE; the call fails when its arguments match
#   GSTUB_<T>_HANG_MATCH      ERE; the call hangs when its arguments match
#   GSTUB_<T>_EXIT            exit status of a failing call (default 1)
#   GSTUB_<T>_MSG             text printed to stdout AND stderr on failure
#   GSTUB_<T>_OUT             text printed to stdout on success
#   GSTUB_<T>_SNAPSHOT        file copied to $GSTUB_DIR/NAME.snapshot at call time
# A hanging call writes its pid to $GSTUB_DIR/hang-NAME.pid and sleeps 30 s.

gs_get() {
  eval "printf '%s' \"\${GSTUB_${gs_var}_$1:-}\""
}

guest_stub() {
  gs_name=$1
  shift
  gs_var=$(printf '%s' "$gs_name" | tr 'a-z.-' 'A-Z__')
  gs_args="$*"
  if [ -n "${GSTUB_LOG:-}" ]; then
    printf '%s%s\n' "$gs_name" "${gs_args:+ $gs_args}" >>"$GSTUB_LOG"
  fi
  gs_snap=$(gs_get SNAPSHOT)
  if [ -n "$gs_snap" ] && [ -n "${GSTUB_DIR:-}" ]; then
    cat "$gs_snap" >"$GSTUB_DIR/$gs_name.snapshot" 2>/dev/null
  fi
  gs_mode=$(gs_get MODE)
  gs_hang=$(gs_get HANG_MATCH)
  gs_fail=$(gs_get FAIL_MATCH)
  if [ -n "$gs_hang" ] && printf '%s' "$gs_args" | grep -Eq -- "$gs_hang"; then
    gs_mode=hang
  fi
  if [ -n "$gs_fail" ] && printf '%s' "$gs_args" | grep -Eq -- "$gs_fail"; then
    gs_mode=fail
  fi
  case "$gs_mode" in
    hang)
      if [ -n "${GSTUB_DIR:-}" ]; then
        printf '%s\n' "$$" >"$GSTUB_DIR/hang-$gs_name.pid"
      fi
      exec sleep 30
      ;;
    fail)
      gs_msg=$(gs_get MSG)
      if [ -z "$gs_msg" ]; then
        gs_msg="$gs_name: stub failure"
      fi
      printf '%s\n' "$gs_msg"
      printf '%s\n' "$gs_msg" >&2
      gs_exit=$(gs_get EXIT)
      exit "${gs_exit:-1}"
      ;;
  esac
  gs_out=$(gs_get OUT)
  if [ -n "$gs_out" ]; then
    printf '%s\n' "$gs_out"
  fi
  return 0
}
