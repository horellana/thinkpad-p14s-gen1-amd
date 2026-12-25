;; Helper of scripts/reuse-kernel.sh, run with:
;;   guix repl -- fetch-item.scm URL STORE-ITEM
;; Asks the daemon to substitute STORE-ITEM from URL only, and exits 0 if the
;; item is in the store afterwards.  It never compiles: there is no derivation
;; to build from.  "guix build STORE-ITEM" exits 0 even without a substitute.
(use-modules (guix store)
             (ice-9 match))

(match (cdr (command-line))
  ((url item)
   (exit
    (with-store store
      (set-build-options store #:substitute-urls (list url))
      ;; A missing substitute raises; the validity check below answers.
      (catch #t
        (lambda () (build-things store (list item)))
        (lambda (key . args)
          (format (current-error-port) "fetch-item: ~a ~s~%" key args)))
      (valid-path? store item)))))
