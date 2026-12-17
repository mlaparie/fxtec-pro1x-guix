;;; systems/rescue.scm — the RAM rescue image, for `fastboot boot'
;;;
;;; An Android boot image with the port's kernel and a small rescue
;;; initramfs ((fxtec-pro1x system rescue), docs/troubleshoot.md):
;;;   guix build --system=aarch64-linux -L modules -f systems/rescue.scm
;;; Built here, root's SSH login takes the PC's deploy key
;;; (~/.ssh/pro1x-guix.pub, made by scripts/flash.sh); without it (CI's
;;; release image), the password 123456.

(use-modules (guix gexp)
             (fxtec-pro1x system rescue))

(define %key
  (string-append (or (getenv "HOME") "/root") "/.ssh/pro1x-guix.pub"))

(pro1x-rescue-image
 #:authorized-keys (if (file-exists? %key)
                       (list (local-file %key "pro1x-guix.pub"))
                       '()))
