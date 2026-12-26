# shellcheck shell=bash
# The jq programs are single-quoted on purpose.
# shellcheck disable=SC2016,SC2034
# Whole runs of kernel-newest-guix.yml on this machine, on the simulator of
# ../sim/run.bash. The scripts that decide are the real ones: newest-guix.sh,
# confirm-kernel.sh and make-substitute-site.sh. Stand-ins replace Guix (bin/guix,
# which knows revisions), Guix's git server, the post-build checks, the boot and
# the export. Load after
# helpers/common, workflows/lib and workflows/sim/run.

# shellcheck disable=SC2153 # WF_FIXTURES is of workflows/lib.bash
NG_FIXTURES="$WF_FIXTURES/newest-guix"
NG_NEWEST=fedcba9876543210fedcba9876543210fedcba98
NG_LATER=0123456789012345678901234567890123456789

# ng_new: as sim_new, with the real scripts, the newest Guix at NG_NEWEST and an
# empty site.
ng_new() {
  local seed
  sim_new
  seed="$SIM/seed"
  # verify.sh and its build stage are the real ones
  cp "$REPO_ROOT/scripts/make-substitute-site.sh" "$REPO_ROOT/scripts/confirm-kernel.sh" \
    "$REPO_ROOT/scripts/verify.sh" "$seed/scripts/"
  cp "$NG_FIXTURES/stubs/export-kernel.sh" "$seed/scripts/"
  cp "$NG_FIXTURES/stubs/post-build" "$seed/scripts/stages/post-build"
  cp "$NG_FIXTURES/stubs/run-level-a.sh" "$seed/scripts/vm/run-level-a.sh"
  sim_git -C "$seed" add -A -f
  sim_git -C "$seed" commit -q -m "the real scripts"
  SIM_BASE=$(git -C "$seed" rev-parse HEAD)
  git -C "$seed" push -q "$SIM_ORIGIN" master master:refs/heads/keyring

  SIM_WORKFLOW=kernel-newest-guix.yml
  SIM_BIN="$NG_FIXTURES/bin"
  export SIM_REAL_GIT
  SIM_REAL_GIT=$(command -v git)
  export SIM_GUIX_URL
  SIM_GUIX_URL=$(sed -n 's/.*(url "\([^"]*\)").*/\1/p' "$seed/ci/channels.lock")
  NG_PINNED=$(sed -nE 's/.*\(commit "([0-9a-f]{40})"\).*/\1/p' "$seed/ci/channels.lock")
  echo "$NG_NEWEST" >"$SIM/newest-commit"
  printf '%s\n' "$NG_NEWEST" "$NG_LATER" >"$SIM/newest-history"
  export SIM_RECIPE='' SIM_UNAUTHENTIC='' SIM_BUILD_FAILS='' SIM_IRREPRODUCIBLE=''
  export SIM_LSREMOTE_FAIL='' SIM_SITE_STATUS='' SIM_POSTBUILD=0
  SIM_EVENT_NAME=schedule SIM_EVENT='{}'
}

ng_run() {
  sim_run || { sim_dump; return 1; }
}

# ng_path COMMIT: the store path of the packaged kernel with that Guix.
ng_path() {
  local hash
  hash=$(printf '%s:7.3.11' "$1" | sha256sum | tr e z)
  echo "/gnu/store/${hash:0:32}-linux-thinkpad-p14s-gen1-amd-7.3.11"
}

ng_hash() {
  local path
  path=$(ng_path "$1")
  path=${path#/gnu/store/}
  echo "${path%%-*}"
}

# ng_site COMMIT...: the live site lists those kernels, newest first, signed as
# the publish jobs sign them.
ng_site() {
  local commit path hash work="$SIM/previous" names=()
  mkdir -p "$SIM/live/nar" "$work"
  echo 'StoreDir: /gnu/store' >"$SIM/live/nix-cache-info"
  echo "a key" >"$work/key"
  for commit in "$@"; do
    path=$(ng_path "$commit")
    hash=$(ng_hash "$commit")
    printf 'previous kernel of %s\n' "$commit" >"$work/nar"
    local sum
    sum=$(sha256sum "$work/nar")
    sum=${sum%% *}
    jq -n --arg p "$path" '{store_path: $p, nar_hash: ("sha256:" + "2" * 52),
      nar_size: 100, references: []}' >"$work/description"
    env -u STUB_LOG -u STUB_SIGN_FAIL "$WF_FIXTURES/../substitute-site/bin/guix" repl -- \
      /scripts/lib/substitute-narinfo.scm sign "$work/key" \
      "$SIM/seed/keys/substitutes.pub" "$work/description" "$work/nar" \
      "nar/$sum.nar.zst" >"$SIM/live/$hash.narinfo" || return 1
    cp "$work/nar" "$SIM/live/nar/$sum.nar.zst"
    names+=("$hash")
  done
  jq -n '{schema: 1, kernels: $ARGS.positional}' --args "${names[@]}" \
    >"$SIM/live/kernels.json"
}

# ng_listed: the hashes the live site lists, on one line.
ng_listed() { jq -r '.kernels | join(" ")' "$SIM/live/kernels.json"; }

# ng_calls EVENT: "job<TAB>Guix commit<TAB>detail" lines, oldest first.
ng_calls() { sim_calls "$1"; }

ng_snapshot() { (cd "$SIM/live" && find . -type f -print0 | sort -z | xargs -0 -r sha256sum); }
