#!/usr/bin/env bash
# Usage: authenticate-channel.sh [DIR]
# Authenticate the channel checkout in DIR (default: .) with
# `guix git authenticate`, from the introduction published in DIR/README.md up
# to DIR's HEAD. DIR needs a local `keyring` branch; guix reports it when it
# is missing.
set -euo pipefail

dir=${1:-.}
readme="$dir/README.md"

[[ -f "$readme" ]] || { echo "authenticate-channel: $readme not found" >&2; exit 1; }

flat=$(tr '\n' ' ' <"$readme")
intro=$(printf '%s\n' "$flat" |
  sed -n 's/.*make-channel-introduction[[:space:]]*"\([^"]*\)"[[:space:]]*(openpgp-fingerprint[[:space:]]*"\([^"]*\)".*/\1|\2/p')

if [[ -z "$intro" ]]; then
  echo "authenticate-channel: no make-channel-introduction with an openpgp-fingerprint in $readme" >&2
  exit 1
fi

commit=${intro%%|*}
fingerprint=${intro#*|}

if [[ ! "$commit" =~ ^[0-9a-fA-F]{40}$ ]]; then
  echo "authenticate-channel: the introduction commit in $readme is not 40 hex digits: $commit" >&2
  exit 1
fi
if [[ -z "${fingerprint//[[:space:]]/}" ]]; then
  echo "authenticate-channel: the introduction fingerprint in $readme is empty" >&2
  exit 1
fi

end=$(git -C "$dir" rev-parse HEAD)
exec guix git authenticate -r "$dir" --end="$end" "$commit" "$fingerprint"
