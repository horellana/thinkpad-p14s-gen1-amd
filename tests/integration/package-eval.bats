#!/usr/bin/env bats
# The channel's package evaluates and resolves with the system guix, offline.
# Needs the guix daemon; never compiles the kernel.

bats_require_minimum_version 1.5.0

setup_file() {
  load ../helpers/common
  # time-machine (T18) needs the real guix checkout cache and the channels of
  # the running guix, both lost once HOME is made private.
  export REAL_XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"
  guix describe -f channels >"$BATS_FILE_TMPDIR/guix-channels.scm" 2>/dev/null || true
}

setup() {
  load ../helpers/common
  common_setup
  CHANNEL="$REPO_ROOT/channel"
  PKG=linux-thinkpad-p14s-gen1-amd
  # Print facts about the package source, one "key: value" per line.
  cat >"$TEST_ROOT/inspect.scm" <<'SCM'
(use-modules (guix packages) (guix base32) (guix store)
             (thinkpad-p14s-gen1-amd packages linux))
(define pkg linux-thinkpad-p14s-gen1-amd)
(define src (package-source pkg))
(define uris (let ((u (origin-uri src))) (if (string? u) (list u) u)))
(format #t "version: ~a~%" (package-version pkg))
(for-each (lambda (u) (format #t "uri: ~a~%" u)) uris)
(format #t "sha256: ~a~%"
        (bytevector->nix-base32-string
         (content-hash-value (origin-hash src))))
(format #t "patches: ~a~%" (length (origin-patches src)))
(format #t "snippet: ~a~%" (if (origin-snippet src) "yes" "no"))
SCM
}

teardown() {
  common_teardown
}

@test "guix show reports the same version as the kernel.org tarball the package downloads" {
  run guix show -L "$CHANNEL" "$PKG"
  [ "$status" -eq 0 ]
  shown=$(printf '%s\n' "$output" | sed -n 's/^version: //p' | head -n1)
  [ -n "$shown" ]
  run guix repl -L "$CHANNEL" "$TEST_ROOT/inspect.scm"
  [ "$status" -eq 0 ]
  uri=$(printf '%s\n' "$output" | sed -n 's/^uri: //p' | head -n1)
  [[ "$uri" == */linux-"$shown".tar.xz ]]
}

@test "package source is the vanilla kernel.org tarball with a pinned hash and no patches or snippet" {
  run guix repl -L "$CHANNEL" "$TEST_ROOT/inspect.scm"
  [ "$status" -eq 0 ]
  version=$(printf '%s\n' "$output" | sed -n 's/^version: //p')
  major=${version%%.*}
  uris=$(printf '%s\n' "$output" | sed -n 's/^uri: //p')
  [ -n "$uris" ]
  while IFS= read -r uri; do
    [[ "$uri" =~ ^https://[^/]*kernel\.org/pub/linux/kernel/v${major}\.x/linux-${version}\.tar\.xz$ ]]
  done <<<"$uris"
  sha=$(printf '%s\n' "$output" | sed -n 's/^sha256: //p')
  [[ "$sha" =~ ^[0-9a-df-np-sv-z]{52}$ ]]
  [[ "$output" == *"patches: 0"* ]]
  [[ "$output" == *"snippet: no"* ]]
  [[ "$output" != *deblob* ]]
  [[ "$output" != *linux-libre* ]]
}

@test "the linux-thinkpad-p14s-gen1-amd module loads and exports a public package" {
  cat >"$TEST_ROOT/public.scm" <<'SCM'
(use-modules (guix packages) (thinkpad-p14s-gen1-amd packages linux))
(format #t "public-package: ~a~%" (package? linux-thinkpad-p14s-gen1-amd))
(format #t "name: ~a~%" (package-name linux-thinkpad-p14s-gen1-amd))
SCM
  run guix repl -L "$CHANNEL" "$TEST_ROOT/public.scm"
  [ "$status" -eq 0 ]
  [[ "$output" == *"public-package: #t"* ]]
  [[ "$output" == *"name: linux-thinkpad-p14s-gen1-amd"* ]]
}

@test "guix build -d resolves the package from the checkout without guix pull" {
  run guix build -L "$CHANNEL" -d "$PKG"
  [ "$status" -eq 0 ]
  [[ "${lines[-1]}" == /gnu/store/*.drv ]]
}

@test "the package builds from a channel pulled over file:// with only the guix channel" {
  [ -s "$BATS_FILE_TMPDIR/guix-channels.scm" ] || skip "cannot describe the running guix channels"
  local repo="$TEST_ROOT/channel-repo"
  copy_repo_tree "$repo" .guix-channel channel
  [ -f "$repo/.guix-channel" ]
  git -C "$repo" init -q -b master
  git -C "$repo" add -A
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid -c commit.gpgsign=false \
    commit -q -m "snapshot"
  {
    printf '(append (list (channel (name (quote thinkpad-p14s-gen1-amd))\n'
    printf '                       (url "file://%s")\n' "$repo"
    printf '                       (branch "master")))\n'
    cat "$BATS_FILE_TMPDIR/guix-channels.scm"
    printf ')\n'
  } >"$TEST_ROOT/channels.scm"
  export XDG_CACHE_HOME="$REAL_XDG_CACHE_HOME"
  # timeout kills guix itself, below CI's BATS_TEST_TIMEOUT (900 s): bats'
  # own timeout leaves the child holding run's output pipe, and the job hangs.
  run timeout -k 30 780 guix time-machine -C "$TEST_ROOT/channels.scm" \
    --disable-authentication -- build -d "$PKG"
  if [ "$status" -ne 0 ]; then
    echo "time-machine exited with status $status (124: killed after 780 s):"
    echo "$output"
  fi
  [ "$status" -eq 0 ]
  [[ "${lines[-1]}" == /gnu/store/*.drv ]]
}

@test "a system with LUKS root and this kernel evaluates with guix system build -d" {
  run guix system build -L "$CHANNEL" -d "$REPO_ROOT/tests/fixtures/system-config.scm"
  [ "$status" -eq 0 ]
  [[ "${lines[-1]}" == /gnu/store/*.drv ]]
}

# linux-libre's generic <series>-<arch>.conf is replaced by our defconfig. If the
# recipe still refers to it, a Guix update that touches that file changes the
# kernel's store path and the laptop cannot use the substitute.
@test "CI-T193 the kernel's build recipe does not contain linux-libre's generic configuration file" {
  # One "source NAME" line per direct source of the ungrafted derivation and one
  # "input NAME" line per output it takes from another, without the store hash.
  cat >"$TEST_ROOT/recipe.scm" <<'SCM'
(use-modules (guix store) (guix packages) (guix derivations)
             (srfi srfi-1) (thinkpad-p14s-gen1-amd packages linux))
(define (show kind path)
  ;; "/gnu/store/", 32 characters of hash and "-" come before the name.
  (format #t "~a ~a~%" kind (string-drop (basename path) 33)))
(with-store store
  (let ((drv (package-derivation store linux-thinkpad-p14s-gen1-amd
                                 #:graft? #f)))
    (for-each (lambda (path) (show "source" path))
              (derivation-sources drv))
    (for-each (lambda (path) (show "input" path))
              (append-map derivation-input-output-paths
                          (derivation-inputs drv)))))
SCM
  run --separate-stderr timeout -k 10 300 guix repl -L "$CHANNEL" -- "$TEST_ROOT/recipe.scm"
  echo "$output"
  echo "$stderr"
  [ "$status" -eq 0 ]
  local recipe=$output
  # Control: the list really is this kernel's recipe.
  command grep -qE '^(source|input) (p14s-gen1-amd\.defconfig|linux-[0-9.]+\.tar\.xz)$' <<<"$recipe"
  run command grep -E '^(source|input) [0-9]+(\.[0-9]+)+-[a-z0-9_]+\.conf$' <<<"$recipe"
  echo "generic configuration in the recipe: $output"
  [ "$status" -eq 1 ]
}
