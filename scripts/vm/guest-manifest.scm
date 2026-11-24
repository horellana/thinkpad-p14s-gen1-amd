;; Guest profile of the level A kernel boot test (scripts/vm/make-initramfs.sh).
;; The tools the checks in guest-checks.sh call. Specialised tools come before
;; busybox, which only fills in sh, poweroff and the small utilities.
(specifications->manifest
 '("util-linux" "kmod" "cryptsetup" "e2fsprogs" "exfatprogs" "dosfstools"
   "ntfs-3g" "cdrkit-libre" "iproute2" "nftables" "coreutils" "busybox"))
