#!/usr/bin/env bash
# Fixture for the Guix installer script. Records, under $CI_FIXTURE_OUT, that
# it ran (one line per run), the value of GUIX_BINARY_FILE_NAME and a copy of
# that file, and the first three lines read from stdin (as "[line]").
set -u
out=${CI_FIXTURE_OUT:?CI_FIXTURE_OUT must name a directory}
mkdir -p "$out"
echo ran >>"$out/installer.ran"
printf '%s\n' "${GUIX_BINARY_FILE_NAME-}" >"$out/binary-name"
if [[ -f "${GUIX_BINARY_FILE_NAME-}" ]]; then
  cp "$GUIX_BINARY_FILE_NAME" "$out/binary-copy"
fi
for _ in 1 2 3; do
  IFS= read -r line || line=EOF
  printf '[%s]\n' "$line" >>"$out/stdin"
done
exit 0
