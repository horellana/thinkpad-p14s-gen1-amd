;; make-artifact.scm TREE OUTDIR: write TREE to OUTDIR/kernel.nar.zst with
;; Guix's own nar writer, and print the nar's "HASH SIZE".
(use-modules (guix serialization) (guix base32) (gcrypt hash) (zstd)
             (rnrs bytevectors) (rnrs io ports))

(define tree (cadr (command-line)))
(define out (caddr (command-line)))

(define nar
  (call-with-values open-bytevector-output-port
    (lambda (port get)
      (write-file tree port)
      (get))))

(let* ((file (open-file (string-append out "/kernel.nar.zst") "wb"))
       (compressed (make-zstd-output-port file)))
  (put-bytevector compressed nar)
  ;; Closing the compressed port ends the frame and closes FILE.
  (close-port compressed))

(format #t "sha256:~a ~a~%"
        (bytevector->nix-base32-string (sha256 nar))
        (bytevector-length nar))
