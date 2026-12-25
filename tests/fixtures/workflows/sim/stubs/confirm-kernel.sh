#!/usr/bin/env bash
# confirm-kernel.sh DESCRIPTION COMMIT SITE_URL: confirms with its own hash.
set -euo pipefail
# shellcheck source=tests/fixtures/workflows/sim/stubs/lib.bash
. "$(dirname "${BASH_SOURCE[0]}")/sim-stub-lib.bash"
record confirm "$@"
(($# == 3)) || refuse "usage"
need_guix
[[ "$2" == "$(git -C "$repo" rev-parse HEAD)" ]] || refuse "not the commit that is checked out"
[[ "$(jq -r .commit "$1")" == "$2" ]] || refuse "the description is of another commit"
[[ "${3%/}" == "$SIM_SITE" ]] || refuse "not the site: $3"
fail_if_asked
printf 'nar_hash=sha256:%s\nsource=build\n' "$(repeat c 52)"
