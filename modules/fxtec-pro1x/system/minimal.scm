;;; fxtec-pro1x/system/minimal.scm — the Pro¹x minimal system: the recovery
;;;
;;; A small system to repair the phone when the mobile system no longer
;;; boots far enough: the same kernel, kernel command line and initrd as the
;;; mobile system (system common), so it unlocks the encrypted root with the
;;; same passphrase prompt on the panel; then SSH over USB (172.16.42.1, root
;;; by key, the user by password), Wi-Fi with the phone's saved
;;; NetworkManager connections, a text login on tty1, and tools: guix,
;;; btrfs-progs, cryptsetup, e2fsprogs, nmcli, vi (nvi), nano, Emacs (emacs-minimal),
;;; rsync, scp/sftp.
;;;
;;; It is never a generation of the phone: it boots from a "Recovery" entry
;;; of U-Boot's menu that deploys do not touch.  scripts/install-recovery.sh
;;; builds pro1x-recovery-boot-entry (an extlinux.conf holding that one entry)
;;; and pins it on the phone at /var/lib/pro1x/recovery.conf, a GC root;
;;; pro1x-boot-menu (services/boot.scm) copies its kernel and initrd to the
;;; plain area and adds the menu line.  /var/guix/profiles/system stays the
;;; mobile system's, so `guix system roll-back' or `switch-generation' in the
;;; recovery act on it.
;;;
;;; The root file system is the mobile system's, and Guix's activation
;;; rewrites /etc/passwd, shadow and group from the system's own accounts:
;;; the mobile system's service accounts and any other user would be dropped,
;;; and come back with new IDs or the template password.  So the recovery
;;; boots through pro1x-recovery-boot, which keeps a copy of these files
;;; before activation, and pro1x-recovery-accounts puts them back once it is
;;; done.  The recovery's own accounts must all exist in the mobile system.
;;;
;;; Build:
;;;   guix system build --system=aarch64-linux -L modules systems/minimal.scm
;;;   guix build --system=aarch64-linux -L modules -f systems/recovery.scm
;;;
;;; State: build-tested only (2026-12-04); not yet booted.

(define-module (fxtec-pro1x system minimal)
  #:export (pro1x-minimal-operating-system
            pro1x-recovery-boot-entry))

(use-modules (gnu)
             (gnu bootloader)
             (guix packages)
             (fxtec-pro1x system common)
             (fxtec-pro1x packages bootloader)
             (gnu packages admin)
             (gnu packages cryptsetup)
             (gnu packages disk)
             (gnu packages emacs)
             (gnu packages linux)
             (gnu packages text-editors)   ; nano, nvi
             (gnu packages rsync)
             (gnu packages ssh)
             (gnu packages version-control)
             (nongnu packages linux)
             (gnu services networking)
             (gnu services shepherd)
             (gnu services ssh)
             (gnu system file-systems)
             (fxtec-pro1x packages firmware)
             (fxtec-pro1x packages kernel)
             (fxtec-pro1x services boot)
             (fxtec-pro1x services hardware)
             (fxtec-pro1x services keyboard)
             (fxtec-pro1x services modem)
             (fxtec-pro1x services usb-network))

;; Where pro1x-recovery-boot keeps the account files of the mobile system.
(define %saved-accounts "/var/lib/pro1x/recovery-accounts")
(define %account-files
  '("passwd" "shadow" "group" "gshadow" "subuid" "subgid"))

(define (pro1x-recovery-boot-script os)
  "Return the boot program of OS for its menu entry: it saves the account
files, then loads OS's own boot program.  The initrd loads it, in its own
Guile, once the root is mounted."
  (program-file "pro1x-recovery-boot"
    #~(begin
        ;; Only if no copy waits: a recovery that stopped before putting the
        ;; files back would otherwise save its own accounts over them.
        (unless (file-exists? #$%saved-accounts)
          (let ((tmp (string-append #$%saved-accounts ".tmp")))
            (false-if-exception (mkdir "/var/lib/pro1x"))
            (false-if-exception (mkdir tmp #o700))
            (for-each (lambda (file)
                        (let ((from (string-append "/etc/" file)))
                          (when (file-exists? from)
                            (copy-file from (string-append tmp "/" file)))))
                      '#$%account-files)
            (rename-file tmp #$%saved-accounts)))
        (primitive-load #$(file-append os "/boot")))))

(define pro1x-recovery-accounts-service
  (simple-service
   'pro1x-recovery-accounts shepherd-root-service-type
   (list
    (shepherd-service
     (provision '(pro1x-recovery-accounts))
     (requirement '(file-systems))
     (one-shot? #t)
     (documentation "Put back the account files that pro1x-recovery-boot
saved before activation.")
     (start
      #~(lambda _
          (when (file-exists? #$%saved-accounts)
            (for-each (lambda (file)
                        (let ((saved (string-append #$%saved-accounts "/" file))
                              (target (string-append "/etc/" file)))
                          (when (file-exists? saved)
                            (copy-file saved (string-append target ".recovery"))
                            (rename-file (string-append target ".recovery")
                                         target)
                            (delete-file saved))))
                      '#$%account-files)
            (rmdir #$%saved-accounts))
          #t))))))

;; The mobile system may have hibernated to the swap file.  It must not
;; resume over a file system the recovery changed: swapon discards the image
;; (util-linux rewrites the swap signature), and the recovery gets swap.
(define pro1x-recovery-swap-service
  (simple-service
   'pro1x-recovery-swap shepherd-root-service-type
   (list
    (shepherd-service
     (provision '(pro1x-recovery-swap))
     (requirement '(file-systems))
     (one-shot? #t)
     (documentation "Use the mobile system's swap file, discarding any
hibernation image in it.")
     (start
      #~(lambda _
          (when (file-exists? "/swap/swapfile")
            (system* #$(file-append util-linux "/sbin/swapon")
                     "/swap/swapfile"))
          #t))))))

(define* (pro1x-minimal-operating-system #:key (root-ssh-keys '()))
  "Return the Pro¹x minimal (recovery) operating system; ROOT-SSH-KEYS are
public key files root may log in with."
(operating-system
  (host-name "pro1x")
  (timezone "UTC")
  (locale "en_US.utf8")
  (label (string-append "Recovery, Linux "
                        (package-version linux-pro1x)))

  ;; ── Kernel and initrd: the mobile system's (system common) ───────────────
  (kernel linux-pro1x)
  (kernel-arguments
   (append %pro1x-kernel-arguments
           ;; Never resume a hibernated mobile system: its image is not of
           ;; this system.
           '("noresume")
           %default-kernel-arguments))
  (initrd-modules %pro1x-initrd-modules)
  (initrd %pro1x-initrd)

  ;; Wi-Fi (ath10k, through the modem: tqftpserv and rmtfs), GPU, DSPs.
  (firmware (list linux-firmware firmware-fxtec-qx1050 wireless-regdb))

  ;; Never installed: `guix system reconfigure' of this file would make it a
  ;; generation of the phone.  Its menu entry is pro1x-recovery-boot-entry.
  (bootloader
   (bootloader-configuration
    (bootloader pro1x-extlinux-bootloader)
    (targets '("/dev/disk/by-partlabel/userdata"))))

  (file-systems
   (cons (pro1x-root-file-system)
         %base-file-systems))

  ;; Groups the mobile system has too (see the commentary).
  (users
   (cons (user-account
          (name "user")
          (group "users")
          (home-directory "/home/user")
          (supplementary-groups '("wheel" "netdev" "video" "input" "audio"))
          ;; Only for an account that does not exist yet; an existing one
          ;; keeps its password.
          (password (crypt "123456" "$6$abc")))
         %base-user-accounts))

  (services
   (append
    (list
     pro1x-recovery-accounts-service
     pro1x-recovery-swap-service

     ;; The clock from the last saved time: TLS and substitutes need it.
     (simple-service 'pro1x-clock shepherd-root-service-type
                     (pro1x-clock-shepherd-service #f))
     (service ntp-service-type
              (ntp-configuration (allow-large-adjustment? #t)))

     ;; USB gadget Ethernet, 172.16.42.1, and DHCP for the PC.
     (service pro1x-usb-network-service-type)

     ;; The keyboard's Fn layer (keyd), as in the mobile system.
     (service pro1x-keyboard-service-type
              (pro1x-keyboard-configuration
               (xkb-layout "us")
               (xkb-variant "intl")))

     ;; tqftpserv and rmtfs: Wi-Fi needs the modem up.  ModemManager comes
     ;; with them; no mobile data unless asked for.
     (service pro1x-modem-service-type
              (pro1x-modem-configuration (volte? #f) (xtra? #f)))

     ;; The plain area at /boot and the U-Boot menu, so that a roll-back
     ;; done here reaches the menu.
     (service pro1x-boot-success-service-type)
     (service pro1x-boot-menu-service-type
              (pro1x-boot-menu-configuration (generations 4)))

     ;; The mobile system's saved Wi-Fi networks; nmcli, nmtui.
     (service network-manager-service-type
              (network-manager-configuration
               (extra-configuration-files
                (list
                 `("unmanaged.conf"
                   ,(plain-file "nm-unmanaged.conf"
                                "[keyfile]\nunmanaged-devices=interface-name:usb0\n"))
                 `("connections.conf"
                   ,(plain-file "nm-connections.conf"
                                "[keyfile]\npath=/var/lib/NetworkManager/system-connections\n"))))))
     (service wpa-supplicant-service-type)

     (service openssh-service-type
              (openssh-configuration
               (password-authentication? #t)
               (permit-root-login 'prohibit-password)
               (authorized-keys (pro1x-root-authorized-keys root-ssh-keys)))))

    ;; Text logins on tty1-6 (mingetty).  The kernel's 16x32 font stays
    ;; (fbcon=font:TER16x32): no console-font service.
    (modify-services %base-services
      (delete console-font-service-type))))

  (packages
   (append
    (list btrfs-progs cryptsetup lvm2 e2fsprogs dosfstools
          nvi nano emacs-minimal
          openssh rsync git iw usbutils)
    %base-packages))))

(define (pro1x-recovery-boot-entry os)
  "Return an extlinux.conf with one entry, booting OS through
pro1x-recovery-boot.  Its closure holds OS: a GC root on it keeps the
recovery."
  (let* ((root (file-system-device (operating-system-root-file-system os)))
         (config (operating-system-bootloader os))
         (entry
          (menu-entry
           (label (operating-system-label os))
           ;; Not operating-system-kernel-file: it names the image of the
           ;; system Guix runs on when this is called (bzImage on a PC under
           ;; `guix build --system'); the phone's is Image.
           (linux (file-append (operating-system-kernel os) "/"
                               (system-linux-image-file-name "aarch64-linux")))
           (linux-arguments
            (cons* (string-append "root="
                                  (file-system-device->string
                                   root #:uuid-type 'dce))
                   #~(string-append "gnu.system=" #$os)
                   #~(string-append "gnu.load="
                                    #$(pro1x-recovery-boot-script os))
                   (operating-system-user-kernel-arguments os)))
           (initrd (operating-system-initrd-file os)))))
    ((bootloader-configuration-file-generator
      (bootloader-configuration-bootloader config))
     config (list entry))))
