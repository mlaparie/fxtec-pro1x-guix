;;; fxtec-pro1x/services/hangover.scm — x86 Windows programs through Hangover
;;;
;;; Puts Hangover (packages/hangover.scm: Wine for AArch64) in the system
;;; profile and picks its 32-bit x86 backend for every session: FEX, or
;;; Box64, which can be faster.  HODLL set in a shell or a launcher script
;;; still wins.  64-bit x86 programs always use FEX (ARM64EC).
;;;
;;; This is separate from (fxtec-pro1x services fex): Hangover carries its
;;; own emulators, while the FEX service runs x86 Linux programs.  An x86
;;; Linux program that starts Windows ones (a game launcher) needs both.
;;; State (2026-11-29, Pro¹x): a 32-bit Direct3D 9 game runs with either
;;; backend.

(define-module (fxtec-pro1x services hangover)
  #:use-module (gnu services)
  #:use-module (gnu system pam)             ; session-environment-service-type
  #:use-module (guix records)
  #:use-module (fxtec-pro1x packages hangover)
  #:export (pro1x-hangover-configuration
            pro1x-hangover-configuration?
            pro1x-hangover-service-type))

(define-record-type* <pro1x-hangover-configuration>
  pro1x-hangover-configuration make-pro1x-hangover-configuration
  pro1x-hangover-configuration?
  (hangover pro1x-hangover-package (default hangover))
  ;; 'fex or 'box64: the emulator for 32-bit x86 code.
  (backend  pro1x-hangover-backend (default 'fex)))

(define (pro1x-hangover-environment config)
  `(("HODLL" . ,(case (pro1x-hangover-backend config)
                  ((fex) "libwow64fex.dll")
                  ((box64) "wowbox64.dll")
                  (else (error "pro1x-hangover: backend is 'fex or 'box64"
                               (pro1x-hangover-backend config)))))))

(define pro1x-hangover-service-type
  (service-type
   (name 'pro1x-hangover)
   (extensions
    (list (service-extension session-environment-service-type
                             pro1x-hangover-environment)
          (service-extension profile-service-type
                             (lambda (config)
                               (list (pro1x-hangover-package config))))))
   (default-value (pro1x-hangover-configuration))
   (description "Install Hangover, Wine for AArch64 with FEX or Box64 for x86
code, and pick its 32-bit backend.")))
