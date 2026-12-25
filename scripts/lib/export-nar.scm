;; Helper of scripts/export-kernel.sh, run with:
;;   guix repl -- export-nar.scm STORE-ITEM ARCHIVE
;; Writes STORE-ITEM's plain nar, compressed with zstd, to ARCHIVE and prints
;; {"nar_hash", "nar_size", "references"} on stdout.  The hash and size are
;; those of the bytes written.  Not "guix archive --export", which signs with
;; the machine's key.
(use-modules (guix base32)
             (guix serialization)
             (guix store)
             (gcrypt hash)
             (json)
             (zstd)
             (ice-9 binary-ports)
             (srfi srfi-11)
             (ice-9 match))

(define (write-archive item archive)
  "Write ITEM's nar to ARCHIVE; return the nar's SHA-256 and size."
  (let-values (((hash-port get-hash) (open-sha256-port))
               ((size) 0))
    (call-with-output-file archive
      (lambda (file)
        (call-with-zstd-output-port file
          (lambda (zstd)
            (define (write! bv start count)
              (put-bytevector zstd bv start count)
              (put-bytevector hash-port bv start count)
              (set! size (+ size count))
              count)
            (let ((port (make-custom-binary-output-port "nar" write!
                                                        #f #f #f)))
              (write-file item port)
              (close-port port)))
          #:level 10))
      #:binary #t)
    (force-output hash-port)
    (values (get-hash) size)))

(match (cdr (command-line))
  ((item archive)
   (let ((refs (with-store store (references store item))))
     (let-values (((hash size) (write-archive item archive)))
       (display (scm->json-string
                 `(("nar_hash" . ,(string-append
                                   "sha256:"
                                   (bytevector->nix-base32-string hash)))
                   ("nar_size" . ,size)
                   ("references" . ,(list->vector refs)))))
       (newline)))))
