;; keygen.scm DIR: write a throwaway Ed25519 key pair (key.sec, key.pub) in the
;; format of Guix's signing keys, and an ACL (acl) that authorizes only it.
;; "guix archive --generate-key" needs root.
(use-modules (gcrypt pk-crypto) (guix pki) (ice-9 match))

(define dir (cadr (command-line)))
(define pair
  (generate-key
   (string->canonical-sexp
    "(genkey (ecdsa (curve Ed25519) (flags rfc6979)))")))

(define (write-key name token)
  (let ((file (string-append dir "/" name)))
    (call-with-output-file file
      (lambda (port)
        (display (canonical-sexp->string (find-sexp-token pair token)) port)))
    (chmod file #o600)))

(write-key "key.sec" 'private-key)
(write-key "key.pub" 'public-key)
(call-with-output-file (string-append dir "/acl")
  (lambda (port)
    (write-acl (public-keys->acl (list (find-sexp-token pair 'public-key)))
               port)))
