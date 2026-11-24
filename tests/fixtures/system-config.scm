;; Minimal operating-system used by tests/integration/package-eval.bats: root
;; ext4 on a LUKS mapped device on NVMe, booted with the channel's kernel.
;; Only evaluated (guix system build -d), never booted.
(use-modules (gnu)
             (thinkpad-p14s-gen1-amd packages linux))

(operating-system
  (host-name "p14s-test")
  (timezone "UTC")
  (locale "en_US.utf8")
  (kernel linux-thinkpad-p14s-gen1-amd)
  (firmware '())
  (bootloader (bootloader-configuration
               (bootloader grub-efi-bootloader)
               (targets '("/boot/efi"))))
  (mapped-devices
   (list (mapped-device
          (source (uuid "12345678-1234-1234-1234-123456789abc"))
          (target "cryptroot")
          (type luks-device-mapping))))
  (file-systems
   (cons* (file-system
            (mount-point "/")
            (device "/dev/mapper/cryptroot")
            (type "ext4")
            (dependencies mapped-devices))
          (file-system
            (mount-point "/boot/efi")
            (device (uuid "1234-ABCD" 'fat32))
            (type "vfat"))
          %base-file-systems)))
