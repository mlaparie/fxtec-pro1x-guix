;;; fxtec-pro1x/services/fex.scm — x86 programs through FEX, transparently
;;;
;;; Registers FEX as the binfmt_misc handler for x86 and x86-64 ELF
;;; binaries, so they run as if native: ./program instead of FEX ./program.
;;; It mounts binfmt_misc and writes the two entries of FEX's own
;;; Data/binfmts/*.conf.in, with FEX's flags POCF (the F flag opens the
;;; interpreter at registration, so it works in containers and namespaces).
;;; Modelled on Guix's qemu-binfmt-service-type.
;;;
;;; It also puts fex-emu (packages/fex.scm) in the system profile, for
;;; FEXRootFSFetcher and FEXConfig.  Each user still needs an x86 root file
;;; system for the libraries (FEXRootFSFetcher, as the user).  The kernel
;;; needs CONFIG_BINFMT_MISC (device/kernel/config.aarch64).
;;;
;;; FEX cannot run inside guix-daemon's build sandbox (it needs its
;;; libraries, and the daemon accepts only one extra chroot directory, see
;;; rag-notes/guix.json), so x86 packages cannot be built on the phone
;;; through it.  The service therefore also registers QEMU's static x86
;;; emulators, disabled.  'sudo x86-emulator qemu' (in the system profile,
;;; and in quick actions) switches every x86 program to QEMU: Guix then
;;; builds x86 packages (guix install, shell or home, --system=x86_64-linux),
;;; and they run, slowly.
;;; 'sudo x86-emulator fex' switches back for speed; 'x86-emulator' alone
;;; says which one is on.  A restart of the service turns FEX back on.
;;;
;;; In a container (guix shell --container, nonguix's Steam) FEX starts,
;;; the F flag opened it, but its libraries are not there: "FEX: error
;;; while loading shared libraries: libfmt.so.12".  The service sets
;;; GUIX_SANDBOX_EXTRA_SHARES (/etc/profile.d), which nonguix's containers
;;; share, to FEX's closure; and it makes /dev/bus/usb, which Steam's
;;; container mounts and the phone, with no USB host bus, lacks.  With
;;; both, Steam's client ran and updated itself (2026-12-01).
;;; State (2026-11-29, Pro¹x): runs x86-64 Electron and Chromium programs.

(define-module (fxtec-pro1x services fex)
  #:use-module (gnu services)
  #:use-module (gnu services base)
  #:use-module (gnu services shepherd)
  #:use-module (gnu system file-systems)
  #:use-module (guix build-system copy)
  #:use-module (guix gexp)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (guix packages)
  #:use-module (guix records)
  #:use-module (ice-9 match)
  #:use-module (gnu packages virtualization)
  #:use-module (fxtec-pro1x packages fex)
  #:export (pro1x-fex-binfmt-configuration
            pro1x-fex-binfmt-configuration?
            pro1x-fex-binfmt-fex
            pro1x-fex-binfmt-qemu
            pro1x-fex-binfmt-service-type
            closure-file))

(define-record-type* <pro1x-fex-binfmt-configuration>
  pro1x-fex-binfmt-configuration make-pro1x-fex-binfmt-configuration
  pro1x-fex-binfmt-configuration?
  ;; The fex-emu package; its bin/FEX is the interpreter.
  (fex pro1x-fex-binfmt-fex (default fex-emu))
  ;; The QEMU package whose static output builds x86 packages
  ;; (x86-emulator);
  ;; #f leaves QEMU out.
  (qemu pro1x-fex-binfmt-qemu (default qemu)))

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

;; QEMU's names for the same two formats.
(define %qemu-names
  '(("FEX-x86" . "qemu-i386")
    ("FEX-x86_64" . "qemu-x86_64")))

;; Each entry: name, magic, mask, interpreter, flags, enabled?.
(define (pro1x-fex-binfmt-entries config)
  (let ((fex (file-append (pro1x-fex-binfmt-fex config) "/bin/FEX"))
        (qemu (pro1x-fex-binfmt-qemu config)))
    (append
     (map (match-lambda
            ((name magic mask)
             #~(list #$name #$magic #$mask #$fex "POCF" #t)))
          %fex-formats)
     (if qemu
         (map (match-lambda
                ((name magic mask)
                 (let ((qemu-name (assoc-ref %qemu-names name)))
                   #~(list #$qemu-name #$magic #$mask
                           (string-append #$qemu:static "/bin/"
                                          #$qemu-name)
                           ;; Guix's qemu-binfmt-service-type flags.
                           "FP" #f))))
              %fex-formats)
         '()))))

(define x86-emulator-program
  (program-file
   "x86-emulator"
   #~(begin
     (use-modules (ice-9 match) (ice-9 rdelim))
     (let ((file (lambda (name)
                   (string-append #$%binfmt-mount-point "/" name)))
           (usage (lambda ()
                    (format (current-error-port) "Usage: x86-emulator [fex|qemu]
Says which emulator runs x86 programs, or switches to FEX (fast) or to
QEMU (slow, but it also works in guix-daemon's builds).~%")
                    (exit 1))))
       (define (set-enabled! name on?)
         (call-with-output-file (file name)
           (lambda (port) (display (if on? "1" "0") port))))
       (match (cdr (command-line))
         (()
          (display (if (and (file-exists? (file "qemu-x86_64"))
                            (string-prefix?
                             "enabled"
                             (call-with-input-file (file "qemu-x86_64")
                               read-line)))
                       "qemu\n"
                       "fex\n")))
         (((and choice (or "fex" "qemu")))
          (unless (zero? (getuid))
            (format (current-error-port) "x86-emulator: run it with sudo.~%")
            (exit 1))
          (let ((fex? (string=? choice "fex")))
            ;; The new one on first: no moment without either.
            (for-each (lambda (name) (set-enabled! name (not fex?)))
                      '("qemu-i386" "qemu-x86_64"))
            (for-each (lambda (name) (set-enabled! name fex?))
                      '("FEX-x86" "FEX-x86_64"))))
         (_ (usage)))))))

;; The profile takes packages only.
(define x86-emulator-package
  (package
    (name "x86-emulator")
    (version "0")
    (source x86-emulator-program)
    (build-system copy-build-system)
    (arguments (list #:install-plan #~'(("x86-emulator" "bin/"))))
    (home-page #f)
    (synopsis "Switch x86 programs between FEX and QEMU")
    (description "x86-emulator turns FEX's binfmt_misc entries off and QEMU's
on, or back, so guix-daemon can build x86 packages.")
    (license license:agpl3+)))

;; ITEM's closure, colon-separated, for GUIX_SANDBOX_EXTRA_SHARES.
(define (closure-file name item)
  (computed-file
   name
   #~(begin
       (use-modules (ice-9 rdelim) (srfi srfi-1))
       ;; The references graph lists each item, its deriver and its
       ;; references; the store file names among them are the closure.
       (let ((items (call-with-input-file "closure"
                      (lambda (port)
                        (let loop ((acc '()))
                          (let ((line (read-line port)))
                            (if (eof-object? line)
                                (delete-duplicates acc)
                                (loop (if (string-prefix? "/gnu/store/" line)
                                          (cons line acc)
                                          acc)))))))))
         (call-with-output-file #$output
           (lambda (port)
             (display (string-join (sort items string<?) ":") port)))))
   #:options `(#:references-graphs (("closure" ,item)))))

(define (fex-sandbox-profile config)
  `(("profile.d/fex-sandbox.sh"
     ,(mixed-text-file
       "fex-sandbox.sh"
       "# FEX's libraries in nonguix's containers (services/fex.scm).\n"
       "GUIX_SANDBOX_EXTRA_SHARES=\"${GUIX_SANDBOX_EXTRA_SHARES:+$GUIX_SANDBOX_EXTRA_SHARES:}$(cat "
       (closure-file "fex-closure" (pro1x-fex-binfmt-fex config)) ")\"\n"
       "export GUIX_SANDBOX_EXTRA_SHARES\n"))))

(define (pro1x-fex-binfmt-shepherd-services config)
  (let ((entries (pro1x-fex-binfmt-entries config)))
    (list
     (shepherd-service
      (provision '(fex-binfmt))
      (requirement '(file-system-/proc/sys/fs/binfmt_misc
                     file-system-/gnu/store))
      (documentation "Run x86 and x86-64 programs through FEX (binfmt_misc).")
      (start #~(lambda _
                 ;; Steam's container mounts it (see above).
                 (for-each (lambda (dir)
                             (unless (file-exists? dir) (mkdir dir)))
                           '("/dev/bus" "/dev/bus/usb"))
                 (for-each
                  (lambda (entry)
                    (let* ((name (list-ref entry 0))
                           (file (string-append #$%binfmt-mount-point
                                                "/" name)))
                      ;; A stale entry (a restart) would make the write fail.
                      (when (file-exists? file)
                        (call-with-output-file file
                          (lambda (port) (display "-1" port))))
                      (call-with-output-file
                          (string-append #$%binfmt-mount-point "/register")
                        (lambda (port)
                          (display (string-append ":" name ":M:0:"
                                                  (list-ref entry 1) ":"
                                                  (list-ref entry 2) ":"
                                                  (list-ref entry 3) ":"
                                                  (list-ref entry 4))
                                   port)))
                      (unless (list-ref entry 5)
                        (call-with-output-file file
                          (lambda (port) (display "0" port))))))
                  (list #$@entries))
                 #t))
      (stop #~(lambda _
                (for-each
                 (lambda (entry)
                   (let ((file (string-append #$%binfmt-mount-point
                                              "/" (car entry))))
                     (when (file-exists? file)
                       (call-with-output-file file
                         (lambda (port) (display "-1" port))))))
                 (list #$@entries))
                #f))))))

(define pro1x-fex-binfmt-service-type
  (service-type
   (name 'pro1x-fex-binfmt)
   (extensions
    (list
     (service-extension etc-service-type fex-sandbox-profile)
     (service-extension file-system-service-type
                        (const (list %binary-format-file-system)))
     (service-extension shepherd-root-service-type
                        pro1x-fex-binfmt-shepherd-services)
     (service-extension profile-service-type
                        (lambda (config)
                          (cons (pro1x-fex-binfmt-fex config)
                                (if (pro1x-fex-binfmt-qemu config)
                                    (list x86-emulator-package)
                                    '()))))))
   (default-value (pro1x-fex-binfmt-configuration))
   (description "Register FEX as the binfmt_misc handler for x86 and x86-64
ELF programs, so they run on the AArch64 phone as if native.")))
