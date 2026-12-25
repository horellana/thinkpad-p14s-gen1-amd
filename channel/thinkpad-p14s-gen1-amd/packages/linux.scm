;;; Linux kernel for the ThinkPad P14s Gen 1 (AMD): vanilla kernel.org source,
;;; a trimmed configuration, built with Guix's linux-libre build recipe.
;;;
;;; This file is only updated by scripts/update-linux.sh.  Never edit
;;; %linux-version or %linux-hash by hand: the script checks the upstream
;;; signature before it writes the hash.
;;;
;;; The configuration lives in aux-files/p14s-gen1-amd.defconfig; regenerate it
;;; with scripts/regenerate-defconfig.sh.  After 'configure', the build checks
;;; the expanded .config against aux-files/required-options.txt and fails if an
;;; option is missing.

(define-module (thinkpad-p14s-gen1-amd packages linux)
  #:use-module (gnu packages linux)
  #:use-module (guix download)
  #:use-module (guix gexp)
  #:use-module (guix packages)
  #:use-module (guix utils)
  #:use-module (guix base32)
  #:use-module (srfi srfi-1)
  #:export (linux-thinkpad-p14s-gen1-amd))

(define %linux-version "7.3.11")

(define %linux-hash "0pn6rzv3zjjn0fy9n7lw9n3z7mrsddk5qkhk7ql73fgk80nv44w1")

(define %linux-source
  (origin
    (method url-fetch)
    (uri (string-append "https://cdn.kernel.org/pub/linux/kernel/v"
                        (version-major %linux-version) ".x/linux-"
                        %linux-version ".tar.xz"))
    (sha256 (base32 %linux-hash))))

(define %check-required-options
  (local-file "aux-files/check-required-options.sh"))

(define %required-options
  (local-file "aux-files/required-options.txt"))

;; linux-libre without its generic configuration file.  This package replaces
;; the 'configure phase that would use it, but the file would stay in the recipe,
;; and every change Guix makes to it would change this kernel's store path: a
;; laptop on another Guix commit than CI could not use CI's substitute.
;; 'make-linux-libre*' is not exported; a rename fails here at load time.
(define %base-linux
  ((@@ (gnu packages linux) make-linux-libre*)
   linux-libre-version linux-libre-gnu-revision linux-libre-source
   '("x86_64-linux")))

(define linux-thinkpad-p14s-gen1-amd
  (let ((base (customize-linux
               #:name "linux-thinkpad-p14s-gen1-amd"
               #:linux %base-linux
               #:source %linux-source
               #:defconfig (local-file "aux-files/p14s-gen1-amd.defconfig")
               #:extra-version "p14s-gen1-amd")))
    (package
      (inherit base)
      (version %linux-version)
      ;; The initrd modules Guix reads through 'base-initrd-modules: the
      ;; laptop's boot path (LUKS on NVMe, USB keyboard for the passphrase)
      ;; plus the Guix test VM's drivers.  linux-libre's own list names
      ;; hardware this kernel does not build.  Guix skips modules listed in
      ;; modules.builtin, so naming a built-in one (nvme, xhci_pci) is safe.
      ;; Every name here is also in keep-modules.list so regeneration keeps it.
      (properties
       (cons `(base-initrd-modules
               . (("x86_64-linux"
                   . ("nvme" "dm-crypt" "xhci_pci" "usbhid" "hid-generic"
                      "virtio_pci" "virtio_blk" "virtio_net" "virtio_console"
                      "9pnet_virtio" "9p" "cirrus-qemu"))))
             (alist-delete 'base-initrd-modules (package-properties base))))
      (arguments
       (substitute-keyword-arguments (package-arguments base)
         ((#:phases phases)
          #~(modify-phases #$phases
              ;; Guix's own check of the expanded .config against the
              ;; defconfig fires inside 'configure and names only side
              ;; effects of a missing option.  When it fails, also report
              ;; which required options are missing, then keep failing.
              ;; Make runs silent here so a failing configuration shows no
              ;; compiler lines (only the kconfig tools get built).
              (replace 'configure
                (lambda* (#:rest arguments)
                  (let ((makeflags (getenv "MAKEFLAGS")))
                    (setenv "MAKEFLAGS" "s")
                    (catch #t
                      (lambda ()
                        (apply (assoc-ref #$phases 'configure) arguments)
                        (if makeflags
                            (setenv "MAKEFLAGS" makeflags)
                            (unsetenv "MAKEFLAGS")))
                      (lambda (key . args)
                        (when (file-exists? ".config")
                          (system* "bash" #$%check-required-options
                                   #$%required-options ".config"))
                        (apply throw key args))))))
              (add-after 'configure 'check-required-options
                (lambda _
                  (invoke "bash" #$%check-required-options
                          #$%required-options ".config"))))))))))
