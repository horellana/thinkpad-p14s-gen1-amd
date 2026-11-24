;; Plain operating-system that does NOT set initrd-modules, booted with the
;; channel's kernel.  Only evaluated (guix system build -d), never booted.
(use-modules (gnu)
             (thinkpad-p14s-gen1-amd packages linux))

(operating-system
  (host-name "p14s-default-initrd")
  (timezone "UTC")
  (locale "en_US.utf8")
  (kernel linux-thinkpad-p14s-gen1-amd)
  (firmware '())
  (bootloader (bootloader-configuration
               (bootloader grub-bootloader)
               (targets '("/dev/sda"))))
  (file-systems
   (cons (file-system
           (mount-point "/")
           (device "/dev/sda1")
           (type "ext4"))
         %base-file-systems)))
