;;; fxtec-pro1x/packages/steam.scm — Steam on the Pro¹x's GPU, through FEX
;;;
;;; nonguix's Steam is an x86 program from end to end, so under FEX
;;; (services/fex.scm) it loads x86 Mesa, and Guix builds x86 Mesa with the
;;; drivers of PC graphics only: "msm: driver missing", software rendering.
;;; Mesa's Adreno drivers, freedreno (OpenGL) and turnip (Vulkan), are not
;;; tied to ARM; built for x86 they drive the phone's Adreno 610 through
;;; the kernel's msm driver, the GPU doing the drawing while only Mesa's own
;;; CPU work is emulated.
;;;
;;;   mesa-freedreno   Mesa with freedreno, turnip, and llvmpipe to fall back
;;;   steam-pro1x      nonguix's (steam-for DRIVER) with it, for its 64-bit
;;;                    and 32-bit libraries
;;;
;;; Run with the FEX service on: guix shell --system=x86_64-linux
;;; steam-pro1x -- steam (its container is built once with QEMU on, see
;;; x86-emulator).
;;;
;;; State (2026-12-01, Pro¹x): Steam's client draws through freedreno on
;;; the Adreno (its processes load freedreno and open renderD128).  Its
;;; Vulkan check finds llvmpipe only, not turnip: not looked into yet.

(define-module (fxtec-pro1x packages steam)
  #:use-module (gnu packages backup)        ; libarchive
  #:use-module (gnu packages gl)
  #:use-module (gnu packages lua)
  #:use-module (guix gexp)
  #:use-module (guix packages)
  #:use-module (guix utils)
  #:use-module (nongnu packages game-client))

(define-public mesa-freedreno
  (package
    (inherit mesa)
    (name "mesa-freedreno")
    (arguments
     (substitute-keyword-arguments (package-arguments mesa)
       ((#:configure-flags flags)
        #~(map (lambda (flag)
                 (cond ((string-prefix? "-Dgallium-drivers=" flag)
                        "-Dgallium-drivers=freedreno,llvmpipe,softpipe,zink")
                       ((string-prefix? "-Dvulkan-drivers=" flag)
                        "-Dvulkan-drivers=freedreno,swrast")
                       (else flag)))
               #$flags))))
    ;; Guix adds these for ARM only.
    (inputs (modify-inputs (package-inputs mesa)
              (append libarchive lua-5.4)))
    (synopsis "Mesa with the Adreno drivers, for x86 programs on the Pro¹x")))

(define-public steam-pro1x
  (package
    (inherit (steam-for mesa-freedreno))
    (name "steam-pro1x")))
