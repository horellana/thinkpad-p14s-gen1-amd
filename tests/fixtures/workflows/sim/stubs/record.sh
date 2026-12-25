#!/usr/bin/env bash
# A real script, with every call recorded.
set -euo pipefail
# shellcheck source=tests/fixtures/workflows/sim/stubs/lib.bash
. "$(dirname "${BASH_SOURCE[0]}")/sim-stub-lib.bash"
name=$(basename "${BASH_SOURCE[0]}" .sh)
record "$name" "$@"
if [[ "$name" == commit-kernel-update ]]; then
  # what the script gets: a private file, and no key in the environment
  stat -c %a -- "$3" >"$SIM/rec/bot.mode"
  cat -- "$3" >"$SIM/rec/bot.content"
  realpath -m -- "$3" >"$SIM/rec/bot.path"
  env >"$SIM/rec/bot.env"
fi
[[ "$name" == report-kernel-update || "$name" == pick-kernel-update ]] || fail_if_asked
exec "$repo/scripts/$name.real.sh" "$@"
