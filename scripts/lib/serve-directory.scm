;; Helper of scripts/reuse-kernel.sh, run with:
;;   guix repl -- serve-directory.scm DIR PORT_FILE
;; Serves the files under DIR over HTTP on 127.0.0.1, on a port the system
;; chooses, written to PORT_FILE once it listens.  It runs until killed.
(use-modules (web server)
             (web request)
             (web response)
             (web uri)
             (ice-9 binary-ports)
             (ice-9 match)
             (srfi srfi-1))

(define (requested-file directory request)
  "Return the file under DIRECTORY that REQUEST names, or #f."
  (let ((parts (split-and-decode-uri-path (uri-path (request-uri request)))))
    ;; Decoded parts: "%2e%2e" is ".." here, and "%2f" is a slash.
    (and (not (any (lambda (part)
                     (or (string=? part "..") (string-index part #\/)))
                   parts))
         (let ((file (string-join (cons directory parts) "/")))
           (and (file-exists? file)
                (eq? 'regular (stat:type (stat file)))
                file)))))

(match (cdr (command-line))
  ((directory port-file)
   (let ((socket (socket PF_INET SOCK_STREAM 0)))
     (bind socket AF_INET INADDR_LOOPBACK 0)
     (listen socket 128)
     ;; Renamed into place, so that it is never read half written.
     (let ((partial (string-append port-file ".new")))
       (call-with-output-file partial
         (lambda (port)
           (display (sockaddr:port (getsockname socket)) port)))
       (rename-file partial port-file))
     (run-server
      (lambda (request body)
        (match (requested-file directory request)
          (#f (values (build-response #:code 404) ""))
          (file (values '((content-type . (application/octet-stream)))
                        (match (call-with-input-file file get-bytevector-all
                                 #:binary #t)
                          ((? eof-object?) "")
                          (content content))))))
      'http (list #:socket socket)))))
