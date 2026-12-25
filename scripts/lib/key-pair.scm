;; Helper of scripts/reuse-kernel.sh, run with:
;;   guix repl -- key-pair.scm DIR
;; Writes a new signing key pair, of the kind "guix archive --generate-key"
;; makes, to DIR/key.sec and DIR/key.pub, readable by their owner only.
(use-modules (gcrypt pk-crypto)
             (ice-9 match))

(match (cdr (command-line))
  ((directory)
   (umask #o177)
   (let ((pair (generate-key
                (string->canonical-sexp
                 "(genkey (ecdsa (curve Ed25519) (flags rfc6979)))"))))
     (for-each (lambda (file type)
                 (call-with-output-file (string-append directory "/" file)
                   (lambda (port)
                     (display (canonical-sexp->string
                               (find-sexp-token pair type))
                              port))))
               '("key.sec" "key.pub")
               '(private-key public-key)))))
