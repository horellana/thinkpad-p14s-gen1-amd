;;; Level B: boot Guix System with the channel kernel in a VM, check that
;;; dockerd runs and that a container starts from a locally loaded image.
;;; Evaluates to one derivation, for `guix build -f'.
(use-modules (gnu) (gnu tests) (gnu system) (gnu system vm)
             (gnu packages containers)
             (guix gexp) (guix store) (guix monads) (guix derivations))

(define %here (dirname (current-filename)))

;; Defines %level-b-docker-image in this module; returns the system.
(define %level-b-system (load (string-append %here "/level-b-os.scm")))

(define %os
  (marionette-operating-system
   (operating-system-with-gc-roots %level-b-system
                                   (list %level-b-docker-image))
   #:imported-modules '((gnu services herd)
                        (guix combinators))))

(define %vm
  (virtual-machine
   (operating-system %os)
   (volatile? #f)
   (memory-size 1024)
   (disk-image-size (* 3000 (expt 2 20)))
   (port-forwardings '())))

(define %test
  (with-imported-modules '((gnu build marionette))
    #~(begin
        (use-modules (srfi srfi-11) (srfi srfi-64)
                     (gnu build marionette))

        (define marionette
          (make-marionette (list #$%vm) #:timeout 120))

        (test-runner-current (system-test-runner #$output))
        (test-begin "level-b")

        (test-assert "system is up"
          (marionette-eval '(begin (use-modules (gnu services herd))
                                   (current-output-port))
                           marionette))

        (test-assert "kernel release ends in -p14s-gen1-amd"
          (marionette-eval
           '(let ((release (utsname:release (uname))))
              (string-suffix? "-p14s-gen1-amd" release))
           marionette))

        (test-assert "dockerd service running"
          (marionette-eval
           '(begin
              (use-modules (gnu services herd))
              (match (start-service 'dockerd)
                (#f #f)
                (('service response-parts ...)
                 (match (assq-ref response-parts 'running)
                   ((pid) pid)))))
           marionette))

        (test-eq "docker run of a locally loaded image exits 0"
          0
          (marionette-eval
           `(begin
              (use-modules (ice-9 popen) (ice-9 rdelim))
              (let* ((docker ,(string-append #$docker-cli "/bin/docker"))
                     (port (open-pipe* OPEN_READ docker "load" "-i"
                                       ,#$%level-b-docker-image))
                     (line (read-line port))
                     (_ (close-pipe port))
                     (image (string-drop line
                                         (string-length "Loaded image: "))))
                (status:exit-val
                 (system* docker "run" "--rm" "--network" "none" image))))
           marionette))

        (test-end))))

;; `guix build -f' wants a derivation, not a monadic value.
(with-store store
  (run-with-store store
    (gexp->derivation "level-b-test" %test)))
