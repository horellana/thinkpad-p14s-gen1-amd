;; http-server.scm ROOT PORT-FILE LOG: serve the files under ROOT on 127.0.0.1,
;; on a port chosen by the system. The port is written to PORT-FILE once the
;; server listens, and every requested path to LOG.
(use-modules (web server) (web request) (web response) (web uri)
             (rnrs bytevectors) (ice-9 binary-ports) (ice-9 match))

(match (command-line)
  ((_ root port-file log-file)
   (let ((sock (socket PF_INET SOCK_STREAM 0))
         (log (open-file log-file "a")))
     (bind sock AF_INET INADDR_LOOPBACK 0)
     (listen sock 16)
     (call-with-output-file (string-append port-file ".new")
       (lambda (port)
         (display (sockaddr:port (getsockname sock)) port)))
     (rename-file (string-append port-file ".new") port-file)
     (run-server
      (lambda (request body)
        (let* ((path (uri-path (request-uri request)))
               (file (string-append root path)))
          (format log "~a~%" path)
          (force-output log)
          (if (and (not (string-contains path ".."))
                   (file-exists? file)
                   (eq? 'regular (stat:type (stat file))))
              (values '((content-type . (application/octet-stream)))
                      (let ((bytes (call-with-input-file file
                                     get-bytevector-all #:binary #t)))
                        (if (eof-object? bytes) (make-bytevector 0) bytes)))
              (values (build-response #:code 404) "not found"))))
      'http (list #:socket sock)))))
