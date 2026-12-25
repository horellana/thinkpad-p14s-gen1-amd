#!/usr/bin/env bash
# make-substitute-site.sh ARTIFACT_DIR KEY_FILE OUT_DIR SITE_URL.
set -euo pipefail
# shellcheck source=tests/fixtures/workflows/sim/stubs/lib.bash
. "$(dirname "${BASH_SOURCE[0]}")/sim-stub-lib.bash"
record sign-site "$@"
(($# == 4)) || refuse "usage"
need_guix
[[ "$(jq -r .commit "$1/kernel.json")" == "$(git -C "$repo" rev-parse HEAD)" ]] ||
  refuse "the description is of another commit"
path=$(jq -r .store_path "$1/kernel.json")
[[ "$path" == "$(store_path)" ]] || refuse "not the kernel of this checkout"
[[ "${4%/}" == "$SIM_SITE" ]] || refuse "not the site: $4"
stat -c %a -- "$2" >"$SIM/rec/site.mode"
cat -- "$2" >"$SIM/rec/site.content"
realpath -m -- "$2" >"$SIM/rec/site.path"
env >"$SIM/rec/site.env"
printf '%s\n' "${SUBSTITUTE_CONFIRMED_HASH-}" >"$SIM/rec/confirmed"
fail_if_asked
hash=${path#/gnu/store/}
mkdir -p "$3"
printf 'StorePath: %s\nNarHash: %s\n' "$path" "${SUBSTITUTE_CONFIRMED_HASH-}" \
  >"$3/${hash%%-*}.narinfo"
echo 'StoreDir: /gnu/store' >"$3/nix-cache-info"
