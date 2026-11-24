#!/usr/bin/env bats
# Level B (Guix System boot test) evaluates offline: the test derivation is
# computed without building anything, and the operating system it boots uses
# the channel kernel, a docker service and a docker image from the store.
# Needs the guix daemon; never compiles the kernel and never boots a VM.
#
# Contract for scripts/vm/level-b-os.scm (loaded with `load`, so its
# definitions land in the loader's module):
#   - the value of the last expression is the <operating-system>;
#   - it defines %level-b-docker-image: a derivation or file-like object
#     (the result of `guix pack -f docker`), never a registry reference string.
# scripts/vm/level-b.scm evaluates to one derivation (the system test), for
# `guix build -f`.

setup() {
  load ../helpers/common
  common_setup
  CHANNEL="$REPO_ROOT/channel"
  LEVEL_B="$REPO_ROOT/scripts/vm/level-b.scm"
  LEVEL_B_OS="$REPO_ROOT/scripts/vm/level-b-os.scm"
  cat >"$TEST_ROOT/inspect-os.scm" <<SCM
(use-modules (guix packages) (guix derivations) (guix gexp) (guix store)
             (gnu system) (gnu services) (gnu services docker)
             (srfi srfi-1))
(define os (load "$LEVEL_B_OS"))
(format #t "operating-system: ~a~%" (operating-system? os))
(format #t "kernel: ~a~%" (package-name (operating-system-kernel os)))
(format #t "docker-service: ~a~%"
        (if (find (lambda (s) (eq? (service-kind s) docker-service-type))
                  (operating-system-services os))
            "yes" "no"))
(define image (and (defined? '%level-b-docker-image)
                   (module-ref (current-module) '%level-b-docker-image)))
(format #t "image-defined: ~a~%" (if image "yes" "no"))
(format #t "image-is-string: ~a~%" (if (string? image) "yes" "no"))
(format #t "image-is-store-item: ~a~%"
        (if (or (derivation? image) (file-like? image)) "yes" "no"))
SCM
}

teardown() {
  common_teardown
}

@test "level-b.scm evaluates to exactly one derivation path without building anything" {
  [ -f "$LEVEL_B" ]
  run guix build -L "$CHANNEL" -d -f "$LEVEL_B"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | command grep -c .)" -eq 1 ]
  [[ "$output" =~ ^/.+\.drv$ ]]
  [ -f "$output" ]
}

# would_be_built: print the store paths of the "would be built" block of a
# `guix build --dry-run` report (the "would be downloaded" block is ignored).
would_be_built() {
  printf '%s\n' "$1" | awk '
    /would be built/ { on = 1; next }
    /^[^[:space:]\/]/ || /^$/ { on = 0 }
    on && /^[[:space:]]*\// { gsub(/[[:space:]]/, ""); print }'
}

@test "a dry run of level-b.scm would only build derivations and leaves the kernel to the test run" {
  [ -f "$LEVEL_B" ]
  run guix build -L "$CHANNEL" --dry-run -f "$LEVEL_B"
  [ "$status" -eq 0 ]
  built=$(would_be_built "$output")
  # Every item to build is a derivation (evaluation realises nothing else).
  while IFS= read -r p; do
    [ -z "$p" ] && continue
    [[ "$p" == *.drv ]]
  done <<<"$built"
  # While the kernel is not built yet, its derivation is among them.
  run guix build -L "$CHANNEL" --dry-run linux-thinkpad-p14s-gen1-amd
  [ "$status" -eq 0 ]
  if [[ -z "$(would_be_built "$output")" ]]; then
    skip "kernel output already exists; nothing to assert about its derivation"
  fi
  [[ "$built" == *linux-thinkpad-p14s-gen1-amd-*.drv* ]]
}

@test "level-b-os.scm describes an operating system with the channel kernel" {
  [ -f "$LEVEL_B_OS" ]
  run guix repl -L "$CHANNEL" "$TEST_ROOT/inspect-os.scm"
  [ "$status" -eq 0 ]
  [[ "$output" == *"operating-system: #t"* ]]
  [[ "$output" == *"kernel: linux-thinkpad-p14s-gen1-amd"* ]]
}

@test "level-b-os.scm includes a docker service" {
  [ -f "$LEVEL_B_OS" ]
  run guix repl -L "$CHANNEL" "$TEST_ROOT/inspect-os.scm"
  [ "$status" -eq 0 ]
  [[ "$output" == *"docker-service: yes"* ]]
}

@test "the docker image of level B is a store item built by guix pack, not a registry reference" {
  [ -f "$LEVEL_B_OS" ]
  run guix repl -L "$CHANNEL" "$TEST_ROOT/inspect-os.scm"
  [ "$status" -eq 0 ]
  [[ "$output" == *"image-defined: yes"* ]]
  [[ "$output" == *"image-is-string: no"* ]]
  [[ "$output" == *"image-is-store-item: yes"* ]]
}
