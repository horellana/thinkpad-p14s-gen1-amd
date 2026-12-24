;; Packages of the CI image, for ci/build-image.sh: the pinned Guix that
;; "guix pull" built, plus the tools of manifest.scm and manifest-kernel.scm.
;; The tools are a profile of their own under share/ci-tools, so they cannot
;; shadow Guix's files.  Reads CI_IMAGE_GUIX_PROFILE (the pulled profile) and
;; CI_IMAGE_REPO (the repository root).
(use-modules (guix profiles) (guix gexp))

(define (repo-manifest file)
  (load (string-append (getenv "CI_IMAGE_REPO") "/" file)))

(define tools
  (profile
   (content (concatenate-manifests
             (list (repo-manifest "manifest.scm")
                   (repo-manifest "manifest-kernel.scm"))))))

(manifest-add
 (profile-manifest (getenv "CI_IMAGE_GUIX_PROFILE"))
 (list (manifest-entry
         (name "ci-tools")
         (version "0")
         (item (computed-file "ci-tools"
                 #~(begin
                     (mkdir #$output)
                     (mkdir (string-append #$output "/share"))
                     (symlink #$tools
                              (string-append #$output "/share/ci-tools"))))))))
