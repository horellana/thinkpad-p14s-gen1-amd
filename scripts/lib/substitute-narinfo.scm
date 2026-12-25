;; Helper of scripts/make-substitute-site.sh, run with:
;;   guix repl -- substitute-narinfo.scm sign KEY_FILE PUBLIC_KEY DESCRIPTION ARCHIVE URL
;;   guix repl -- substitute-narinfo.scm verify PUBLIC_KEY NARINFO_FILE
;; "sign" checks that ARCHIVE, a zstd-compressed nar, has the nar hash and size
;; of DESCRIPTION (kernel.json) and prints its signed narinfo on stdout.
;; "verify" exits 0 if NARINFO_FILE is signed by PUBLIC_KEY.
;; No message may hold the content of KEY_FILE, so errors raised while the key
;; is in use are replaced by fixed ones, without a backtrace.
(use-modules (gcrypt base64)
             (gcrypt hash)
             (gcrypt pk-crypto)
             (guix base32)
             (guix narinfo)
             (guix pki)
             (json)
             (zstd)
             (rnrs bytevectors)
             (ice-9 binary-ports)
             (ice-9 textual-ports)
             (ice-9 match))

(define (fail message)
  (format (current-error-port) "substitute-narinfo: ~a~%" message)
  (exit 1))

(define-syntax-rule (or-fail message body ...)
  ;; Evaluate BODY; on any error, fail with MESSAGE and nothing else.
  (catch #t
    (lambda () body ...)
    (lambda _ (fail message))))

(define (read-key file type)
  "Return the canonical sexp in FILE, which must be a key of TYPE."
  (let ((key (string->canonical-sexp
              (call-with-input-file file get-string-all))))
    (unless (find-sexp-token key type)
      (error "wrong kind of key"))
    key))

(define (signed-by? narinfo public-key)
  "Return true if the text NARINFO has a valid signature of PUBLIC-KEY."
  (valid-narinfo? (string->narinfo narinfo "https://localhost")
                  ;; In native sexp form, as (current-acl) returns it.
                  (public-keys->acl (list public-key))))

(define (nar-hash+size archive limit)
  "Return the SHA-256, as in a narinfo, and the size of the nar compressed in
ARCHIVE.  Stop reading past LIMIT bytes."
  (call-with-values open-sha256-port
    (lambda (hash-port get-hash)
      (define buffer (make-bytevector 65536))
      (define size
        (call-with-input-file archive
          (lambda (file)
            (call-with-zstd-input-port file
              (lambda (nar)
                (let loop ((size 0))
                  (let ((count (get-bytevector-n! nar buffer 0
                                                  (bytevector-length buffer))))
                    (cond ((or (eof-object? count) (> size limit)) size)
                          (else
                           (put-bytevector hash-port buffer 0 count)
                           (loop (+ size count)))))))))
          #:binary #t))
      (force-output hash-port)
      (values (string-append "sha256:"
                             (bytevector->nix-base32-string (get-hash)))
              size))))

(define (sign-narinfo key-file public-file description archive url)
  (define public-key
    (or-fail "cannot read the public key"
      (read-key public-file 'public-key)))
  (define secret-key
    (or-fail "the key file does not hold a private key"
      (read-key key-file 'private-key)))
  (define facts
    (or-fail "cannot read the description"
      (call-with-input-file description json->scm)))
  (define (fact name)
    (assoc-ref facts name))

  (call-with-values
      (lambda ()
        (or-fail "cannot decompress the archive"
          (nar-hash+size archive (fact "nar_size"))))
    (lambda (hash size)
      (unless (and (equal? hash (fact "nar_hash"))
                   (equal? size (fact "nar_size")))
        (fail "the archive does not hold the nar of the description"))
      ;; The same text and signature as (guix scripts publish), which can only
      ;; sign with the machine's key.
      (let* ((info (format #f "\
StorePath: ~a
NarHash: ~a
NarSize: ~d
References: ~a~%"
                           (fact "store_path") hash size
                           (string-join
                            (map basename (vector->list (fact "references")))
                            " ")))
             (signature
              (or-fail "cannot sign with this key"
                (canonical-sexp->string
                 (signature-sexp
                  (bytevector->hash-data (sha256 (string->utf8 info))
                                         #:key-type (key-type public-key))
                  secret-key public-key))))
             (narinfo
              (format #f "~aSignature: 1;ci;~a
URL: ~a
Compression: zstd
FileSize: ~d~%"
                      info (base64-encode (string->utf8 signature))
                      url (stat:size (stat archive)))))
        (unless (or-fail "cannot verify the signature"
                  (signed-by? narinfo public-key))
          (fail "the private key does not match the public key"))
        (display narinfo)))))

(match (cdr (command-line))
  (("sign" key-file public-file description archive url)
   (sign-narinfo key-file public-file description archive url))
  (("verify" public-file file)
   (unless (or-fail "cannot verify the narinfo"
             (signed-by? (call-with-input-file file get-string-all)
                         (read-key public-file 'public-key)))
     (exit 1)))
  (_
   (fail "usage: sign KEY_FILE PUBLIC_KEY DESCRIPTION ARCHIVE URL | \
verify PUBLIC_KEY NARINFO_FILE")))
