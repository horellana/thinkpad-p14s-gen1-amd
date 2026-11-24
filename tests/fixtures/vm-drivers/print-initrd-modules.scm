;; Print the initrd modules Guix would take from this kernel package, one
;; "module: NAME" line each.  Uses Guix's own base-initrd-modules, which reads
;; the package property 'base-initrd-modules (an alist keyed by system, e.g.
;; ("x86_64-linux" . ("nvme" ...))) and falls back to linux-libre's when the
;; package has none.
(use-modules (gnu system linux-initrd)
             (thinkpad-p14s-gen1-amd packages linux))
(for-each (lambda (m) (format #t "module: ~a~%" m))
          (base-initrd-modules linux-thinkpad-p14s-gen1-amd "x86_64-linux"))
