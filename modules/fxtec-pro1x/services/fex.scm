;;; fxtec-pro1x/services/fex.scm — x86 programs through FEX, transparently
;;;
;;; Registers FEX as the binfmt_misc handler for x86 and x86-64 ELF
;;; binaries, so they run as if native: ./program instead of FEX ./program.
;;; It mounts binfmt_misc and writes the two entries of FEX's own
;;; Data/binfmts/*.conf.in, with FEX's flags POCF (the F flag opens the
;;; interpreter at registration, so it works in containers and namespaces).
;;; Modelled on Guix's qemu-binfmt-service-type.
;;;
;;; FEX and the libraries it links are also put in guix-daemon's build
;;; chroot, so the daemon can build x86 derivations (--system=x86_64-linux or
;;; i686-linux) when no substitute exists: without them, an x86 builder
;;; failed with "executing guile: No such file or directory", since the F
;;; flag opens FEX itself but not its dynamic libraries (2026-12-01, the
;;; Steam container's profile).  Guix's qemu-binfmt needs none: its QEMU is
;;; static.
;;;
;;; It also puts fex-emu (packages/fex.scm) in the system profile, for
;;; FEXRootFSFetcher and FEXConfig.  Each user still needs an x86 root file
;;; system for the libraries (FEXRootFSFetcher, as the user).  The kernel
;;; needs CONFIG_BINFMT_MISC (device/kernel/config.aarch64).
;;; State (2026-11-29, Pro¹x): runs x86-64 Electron and Chromium programs.

(define-module (fxtec-pro1x services fex)
  #:use-module (gnu services)
  #:use-module (gnu services base)
  #:use-module (gnu services shepherd)
  #:use-module (gnu system file-systems)
  #:use-module (guix gexp)
  #:use-module (guix records)
  #:use-module (fxtec-pro1x packages fex)
  #:export (pro1x-fex-binfmt-configuration
            pro1x-fex-binfmt-configuration?
            pro1x-fex-binfmt-fex
            pro1x-fex-binfmt-service-type))

(define-record-type* <pro1x-fex-binfmt-configuration>
  pro1x-fex-binfmt-configuration make-pro1x-fex-binfmt-configuration
  pro1x-fex-binfmt-configuration?
  ;; The fex-emu package; its bin/FEX is the interpreter.
  (fex pro1x-fex-binfmt-fex (default fex-emu)))

(define %binfmt-mount-point
  (file-system-mount-point %binary-format-file-system))

;; Name, magic and mask of FEX's Data/binfmts/FEX-*.conf.in (FEX 2611),
;; in the kernel's \x notation.
(define %fex-formats
  '(("FEX-x86"
     "\\x7fELF\\x01\\x01\\x01\\x00\\x00\\x00\\x00\\x00\\x00\\x00\\x00\\x00\\x02\\x00\\x03\\x00"
     "\\xff\\xff\\xff\\xff\\xff\\xfe\\xfe\\x00\\x00\\x00\\x00\\xff\\xff\\xff\\xff\\xff\\xfe\\xff\\xff\\xff")
    ("FEX-x86_64"
     "\\x7fELF\\x02\\x01\\x01\\x00\\x00\\x00\\x00\\x00\\x00\\x00\\x00\\x00\\x02\\x00\\x3e\\x00"
     "\\xff\\xff\\xff\\xff\\xff\\xfe\\xfe\\x00\\x00\\x00\\x00\\xff\\xff\\xff\\xff\\xff\\xfe\\xff\\xff\\xff")))

(define (pro1x-fex-binfmt-shepherd-services config)
  (let ((fex (file-append (pro1x-fex-binfmt-fex config) "/bin/FEX")))
    (list
     (shepherd-service
      (provision '(fex-binfmt))
      (requirement '(file-system-/proc/sys/fs/binfmt_misc
                     file-system-/gnu/store))
      (documentation "Run x86 and x86-64 programs through FEX (binfmt_misc).")
      (start #~(lambda _
                 (for-each
                  (lambda (format)
                    (let ((name (car format)))
                      ;; A stale entry (a restart) would make the write fail.
                      (when (file-exists? (string-append #$%binfmt-mount-point
                                                         "/" name))
                        (call-with-output-file
                            (string-append #$%binfmt-mount-point "/" name)
                          (lambda (port) (display "-1" port))))
                      (call-with-output-file
                          (string-append #$%binfmt-mount-point "/register")
                        (lambda (port)
                          (display (string-append ":" name ":M:0:"
                                                  (cadr format) ":"
                                                  (caddr format) ":"
                                                  #$fex ":POCF")
                                   port)))))
                  '#$%fex-formats)
                 #t))
      (stop #~(lambda _
                (for-each
                 (lambda (name)
                   (let ((file (string-append #$%binfmt-mount-point "/" name)))
                     (when (file-exists? file)
                       (call-with-output-file file
                         (lambda (port) (display "-1" port))))))
                 '#$(map car %fex-formats))
                #f))))))

(define pro1x-fex-binfmt-service-type
  (service-type
   (name 'pro1x-fex-binfmt)
   (extensions
    (list
     (service-extension file-system-service-type
                        (const (list %binary-format-file-system)))
     (service-extension shepherd-root-service-type
                        pro1x-fex-binfmt-shepherd-services)
     (service-extension profile-service-type
                        (lambda (config)
                          (list (pro1x-fex-binfmt-fex config))))
     (service-extension guix-service-type
                        (lambda (config)
                          (guix-extension
                           (chroot-directories
                            (list (pro1x-fex-binfmt-fex config))))))))
   (default-value (pro1x-fex-binfmt-configuration))
   (description "Register FEX as the binfmt_misc handler for x86 and x86-64
ELF programs, so they run on the AArch64 phone as if native.")))
