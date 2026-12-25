;; Store and nar operations for tests/integration/export-kernel.bats, run with
;; "guix repl -- store.scm COMMAND ARG...":
;;   add-tree DIR         add a copy of DIR to the store, print its path
;;   add-referring        add a text item and another referring to it, print
;;                        the referred path, then the referring one
;;   nar ITEM FILE        write ITEM's plain nar to FILE
;;   unzstd ARCHIVE FILE  decompress ARCHIVE into FILE
;;   restore NAR DEST     restore the nar NAR as DEST
(use-modules (guix store)
             (guix serialization)
             (zstd)
             (ice-9 binary-ports)
             (ice-9 match))

(define (copy-port in out)
  (let loop ()
    (let ((chunk (get-bytevector-some in)))
      (unless (eof-object? chunk)
        (put-bytevector out chunk)
        (loop)))))

(match (cdr (command-line))
  (("add-tree" dir)
   (with-store store
     (display (add-to-store store "export-kernel-test-tree" #t "sha256" dir))
     (newline)))
  (("add-referring")
   (with-store store
     (let* ((dep (add-text-to-store store "export-kernel-test-dep"
                                    "referred to\n"))
            (item (add-text-to-store store "export-kernel-test-referring"
                                     (string-append "see " dep "\n")
                                     (list dep))))
       (format #t "~a~%~a~%" dep item))))
  (("nar" item file)
   (call-with-output-file file
     (lambda (port) (write-file item port))
     #:binary #t))
  (("unzstd" archive file)
   (call-with-input-file archive
     (lambda (in)
       (call-with-zstd-input-port in
         (lambda (plain)
           (call-with-output-file file
             (lambda (out) (copy-port plain out))
             #:binary #t))))
     #:binary #t))
  (("restore" nar dest)
   (call-with-input-file nar
     (lambda (port) (restore-file port dest))
     #:binary #t)))
