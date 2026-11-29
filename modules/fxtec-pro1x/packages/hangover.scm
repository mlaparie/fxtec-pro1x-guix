(define-module (fxtec-pro1x packages hangover)
  #:use-module (gnu packages audio)
  #:use-module (gnu packages base)
  #:use-module (gnu packages bash)
  #:use-module (gnu packages compression)
  #:use-module (gnu packages elf)
  #:use-module (gnu packages fontutils)
  #:use-module (gnu packages freedesktop)
  #:use-module (gnu packages gcc)
  #:use-module (gnu packages gl)
  #:use-module (gnu packages glib)
  #:use-module (gnu packages gstreamer)
  #:use-module (gnu packages libusb)
  #:use-module (gnu packages linux)
  #:use-module (gnu packages ncurses)
  #:use-module (gnu packages pulseaudio)
  #:use-module (gnu packages tls)
  #:use-module (gnu packages vulkan)
  #:use-module (gnu packages xdisorg)
  #:use-module (gnu packages xorg)
  #:use-module (guix build-system gnu)
  #:use-module (guix download)
  #:use-module (guix gexp)
  #:use-module (guix packages)
  #:use-module ((guix licenses) #:prefix license:))

;; Hangover: Wine for AArch64 with an x86 emulator as its CPU backend, so
;; 32-bit and 64-bit x86 Windows programs run in a native ARM64 Wine.  This
;; repackages upstream's Debian 13 build: hangover-wine, FEX as
;; libwow64fex.dll (32-bit, WoW64) and libarm64ecfex.dll (64-bit, ARM64EC),
;; and Box64 as wowbox64.dll (32-bit only).  Its 43 native files are pointed
;; at Guix's libraries; the Windows DLLs are used as they are.  Built from
;; source it needs llvm-mingw (aarch64, arm64ec and i686 mingw targets),
;; which Guix does not have yet.
;;
;; HODLL picks the 32-bit backend: libwow64fex.dll (the default here) or
;; wowbox64.dll; (fxtec-pro1x services hangover) sets it system-wide.  These
;; emulators are built into Hangover; it does not use the system FEX.
;;
;; The author's private channel (mlaparie packages hangover) has the same
;; package; keep the two in sync.
;;
;; Not linked: winedmo.so wants FFmpeg 7 (libavcodec.so.61), which Guix does
;; not have (6.1 and 8.1), so Media Foundation video decoding is missing;
;; sane.so and gphoto2 (scanners, cameras) are left out.
;; State (2026-11-29, Pro¹x): a 32-bit Direct3D 9 game runs with OpenGL on
;; the Adreno (wined3d), with either backend; Box64 is faster for it.
;; DXVK 2.x does not start: turnip offers no Vulkan 1.3 on the Adreno 610.

;; Libraries Wine's native parts link (readelf NEEDED) or dlopen.
(define %hangover-runtime-inputs
  (list alsa-lib dbus eudev fontconfig freetype `(,gcc "lib") glib gnutls
        gst-plugins-base gstreamer libusb libx11 libxcomposite libxcursor
        libxext libxfixes libxi libxinerama libxkbcommon libxrandr libxrender
        libxxf86vm mesa ncurses pulseaudio vulkan-loader wayland))

(define-public hangover
  (package
    (name "hangover")
    (version "11.16")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://github.com/AndreRH/hangover/releases/"
                           "download/hangover-" version "/hangover_" version
                           "_debian13_trixie_arm64.tar"))
       (sha256
        (base32 "06l6bsjfybsrq547fhrjywkfn180mh33ph7ligvhag5b0dckyjdm"))))
    (build-system gnu-build-system)
    (supported-systems '("aarch64-linux"))
    (arguments
     (list
      #:tests? #f
      #:strip-binaries? #f
      #:validate-runpath? #f            ;winedmo.so, see above
      #:phases
      #~(modify-phases %standard-phases
          (replace 'unpack
            (lambda* (#:key source #:allow-other-keys)
              (invoke "tar" "xf" source)
              (mkdir "root")
              (for-each
               (lambda (deb)
                 (invoke "ar" "x" deb)
                 (invoke "tar" "xf" (car (find-files "." "^data\\.tar"))
                         "-C" "root")
                 (for-each delete-file (find-files "." "^(data|control)\\.tar"))
                 (delete-file "debian-binary"))
               (append (find-files "." "^hangover-wine_.*\\.deb$")
                       (find-files "." "^hangover-(lib(wow64|arm64ec)fex|wowbox64)_.*\\.deb$")))
              (chdir "root")))
          (delete 'configure)
          (delete 'build)
          (replace 'install
            (lambda _
              (copy-recursively "usr" #$output)
              (delete-file-recursively (string-append #$output "/share/doc"))))
          (add-after 'install 'patch-elf
            (lambda* (#:key inputs #:allow-other-keys)
              (let* ((unix (string-append #$output "/lib/wine/aarch64-unix"))
                     ;; The linked libraries and the ones Wine dlopens.
                     (libs (map (lambda (dir) (string-append dir "/lib"))
                                (list #$@(map (lambda (input)
                                                (if (pair? input)
                                                    (gexp-input (car input)
                                                                (cadr input))
                                                    input))
                                              %hangover-runtime-inputs))))
                     (rpath (string-join (cons unix libs) ":"))
                     (ld (search-input-file inputs "/lib/ld-linux-aarch64.so.1")))
                ;; Programs (they have a loader) get Guix's loader and the
                ;; RUNPATH, libraries the RUNPATH.  wine-preloader is static:
                ;; patchelf would break it (SIGILL), so it is left as is.
                (define (program? file)
                  (zero? (system* "patchelf" "--print-interpreter" file)))
                (for-each
                 (lambda (file)
                   (when (elf-file? file)
                     (cond ((program? file)
                            (invoke "patchelf" "--set-interpreter" ld
                                    "--set-rpath" rpath file))
                           ((string-suffix? ".so" file)
                            (invoke "patchelf" "--set-rpath" rpath file)))))
                 (append (find-files (string-append #$output "/bin"))
                         (find-files unix))))))
          (add-after 'patch-elf 'wrap-wine
            ;; Hangover picks its 32-bit x86 backend from HODLL: FEX unless
            ;; it is set (wowbox64.dll for Box64).
            (lambda _
              (let ((wine (string-append #$output "/bin/wine")))
                (rename-file wine (string-append wine "-hangover"))
                (call-with-output-file wine
                  (lambda (port)
                    (format port "#!~a
export HODLL=\"${HODLL:-libwow64fex.dll}\"
exec \"~a-hangover\" \"$@\"~%"
                            #$(file-append bash-minimal "/bin/sh") wine)))
                (chmod wine #o755)))))))
    (native-inputs (list binutils patchelf xz zstd))
    (inputs (cons bash-minimal %hangover-runtime-inputs))
    (home-page "https://github.com/AndreRH/hangover")
    (synopsis "Run x86 Windows programs on AArch64 with Wine and FEX or Box64")
    (description
     "Hangover is Wine for AArch64 with an x86 emulator loaded as Wine's
WoW64 and ARM64EC CPU backend, so 32-bit and 64-bit x86 Windows programs run
in a native ARM64 Wine.  This package repackages upstream's binaries.  The
32-bit backend is FEX (@file{libwow64fex.dll}, the default) or Box64
(@file{wowbox64.dll}), picked with @env{HODLL}; 64-bit programs use FEX.")
    ;; Wine is LGPL 2.1+; FEX and Box64 are MIT.
    (license (list license:lgpl2.1+ license:expat))))
