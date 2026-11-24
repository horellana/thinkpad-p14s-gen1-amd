# shellcheck shell=bash
# Sourced library: no side effects on source, no shell options changed.

# kernel_release <linux.scm>: print the release string the built kernel
# reports (<X.Y.Z>-p14s-gen1-amd), derived from the single
# (define %linux-version "X.Y[.Z]") line. X.Y maps to X.Y.0.
# Exit 1 with no output if the file is missing, the define is not unique,
# or the quoted value is not X.Y or X.Y.Z.
kernel_release() {
  local file=${1-} lines count version
  [[ -f "$file" ]] || return 1
  lines=$(command grep -E '\(define[[:space:]]+%linux-version([[:space:])]|$)' "$file") || return 1
  count=$(printf '%s\n' "$lines" | command grep -c .)
  [[ "$count" -eq 1 ]] || return 1
  version=$(printf '%s\n' "$lines" |
    command sed -n -E 's/^.*\(define[[:space:]]+%linux-version[[:space:]]+"([^"]*)"[[:space:]]*\).*$/\1/p')
  [[ "$version" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || return 1
  [[ "$version" == *.*.* ]] || version="$version.0"
  printf '%s-p14s-gen1-amd\n' "$version"
}
