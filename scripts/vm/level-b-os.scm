;;; Level B operating system: Guix System with the channel kernel and Docker.
;;; Loaded with `load`; the value of the last expression is the
;;; <operating-system>.  Also defines %level-b-docker-image.
(use-modules (gnu) (gnu tests) (gnu system)
             (gnu services) (gnu services dbus) (gnu services desktop)
             (gnu services docker) (gnu services networking)
             (gnu packages base) (gnu packages containers)
             (guix gexp) (guix grafts) (guix monads) (guix packages)
             (guix profiles) (guix store)
             ((guix scripts pack) #:prefix pack:)
             (thinkpad-p14s-gen1-amd packages linux))

;; A tiny image built offline with `guix pack -f docker`, like Guix's own
;; docker system test: no registry is involved.  Its entry point is
;; `hello', which exits 0.
(define %level-b-docker-image
  (with-store store
    (run-with-store store
      (mlet* %store-monad
          ((_ (set-grafting #f))
           (profile (profile-derivation (packages->manifest (list hello))
                                        #:hooks '()
                                        #:locales? #f)))
        (pack:docker-image "level-b-image" profile
                           #:entry-point "bin/hello"
                           #:localstatedir? #t)))))

;; The last expression: the system under test.  VM defaults are kept.
(operating-system
  (inherit (simple-operating-system
            (service dhcpcd-service-type)
            (service dbus-root-service-type)
            (service polkit-service-type)
            (service elogind-service-type)
            (service containerd-service-type)
            (service docker-service-type)))
  (kernel linux-thinkpad-p14s-gen1-amd))
