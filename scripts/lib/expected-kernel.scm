;; Helper of scripts/make-substitute-site.sh, run with:
;;   guix repl -L CHANNEL -- expected-kernel.scm
;; Prints the store path that CHANNEL's kernel builds to.  It only computes the
;; derivation and builds nothing.
;; The package is taken from the module's variable: a search by name and
;; version could pick another channel's package.
(use-modules (guix derivations)
             (guix packages)
             (guix store)
             (thinkpad-p14s-gen1-amd packages linux))

(with-store store
  ;; Ungrafted: the path of the build itself, which is what gets exported.
  (display (derivation->output-path
            (package-derivation store linux-thinkpad-p14s-gen1-amd
                                #:graft? #f)))
  (newline))
