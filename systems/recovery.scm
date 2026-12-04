;;; systems/recovery.scm — the Recovery boot entry of systems/minimal.scm
;;;
;;; An extlinux.conf with one entry that boots the minimal system; its
;;; closure holds the whole system.  scripts/deploy.sh builds it with each
;;; system deploy and pins it on the phone (/var/lib/pro1x/recovery.conf, a GC root):
;;;   guix build --system=aarch64-linux -L modules -f systems/recovery.scm

(use-modules (fxtec-pro1x system minimal))

(pro1x-recovery-boot-entry
 (load (string-append (dirname (current-filename)) "/minimal.scm")))
