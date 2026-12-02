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
;;;   steam-pro1x-launcher
;;;                    pro1x-steam: starts steam-pro1x with FEX and window
;;;                    settings that lighten it, and tunes FEX per game by
;;;                    itself (device/steam/pro1x-steam, -game)
;;;   steam-hangover   a Steam compatibility tool that runs Windows games in
;;;                    Hangover, the native ARM64 Wine, instead of Proton
;;;
;;; Run with the FEX service on: guix shell --system=x86_64-linux
;;; steam-pro1x -- steam (its container is built once with QEMU on, see
;;; x86-emulator).
;;;
;;; The Adreno 610 has no hardware multiview, so turnip offers Vulkan 1.0
;;; only, too old for Steam and for DXVK.  With multiview emulated (what
;;; TU_DEBUG=noconform does) it offers Vulkan 1.3 with every feature DXVK
;;; 2.x needs; mesa-freedreno always does that.  Only multiview itself (VR)
;;; is outside the specification then.
;;;
;;; steam-hangover: Proton is an x86 Wine, so FEX would emulate Wine as a
;;; whole; Hangover emulates only the game's x86 code.  The tool needs
;;; Hangover's files inside Steam's container and Steam to know about it,
;;; which (fxtec-pro1x services hangover) does.  Pick it per game in
;;; Properties > Compatibility.  A game that needs the Steam client running
;;; (the Steam API, Steam's DRM) does not start under it: Proton's bridge
;;; between Windows games and Steam (lsteamclient) is not in Hangover.  Use
;;; Proton for those.
;;;
;;; State (2026-12-01, Pro¹x): Steam's client draws through freedreno on
;;; the Adreno (its processes load freedreno and open renderD128); x86
;;; vulkaninfo under FEX finds turnip, Vulkan 1.3 with multiview emulated,
;;; and Steam's own Vulkan check picks "Turnip Adreno (TM) 610".
;;; steam-hangover: not yet run with a game.
;;; steam-pro1x-launcher: its scripts tested against fake files (2026-12-02);
;;; on the phone, see TODO.org.

(define-module (fxtec-pro1x packages steam)
  #:use-module (gnu packages backup)        ; libarchive
  #:use-module (gnu packages base)
  #:use-module (gnu packages bash)
  #:use-module (gnu packages gcc)
  #:use-module (gnu packages gl)
  #:use-module (gnu packages lua)
  #:use-module (gnu packages web)           ; jq
  #:use-module (guix build-system copy)
  #:use-module (guix build-system trivial)
  #:use-module (guix gexp)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (guix packages)
  #:use-module (guix utils)
  #:use-module (nongnu packages game-client)
  #:use-module (fxtec-pro1x files)
  #:use-module (fxtec-pro1x packages hangover)
  #:export (steam-hangover-for))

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
               #$flags))
       ((#:phases phases)
        #~(modify-phases #$phases
            ;; Vulkan 1.3 on the Adreno 610, see above.
            (add-after 'unpack 'emulate-multiview
              (lambda _
                (substitute* "src/freedreno/vulkan/tu_device.cc"
                  (("return device->info->props\\.has_hw_multiview \\|\\| TU_DEBUG\\(NOCONFORM\\);")
                   "return true;"))))))))
    ;; Guix adds these for ARM only.
    (inputs (modify-inputs (package-inputs mesa)
              (append libarchive lua-5.4)))
    (synopsis "Mesa with the Adreno drivers, for x86 programs on the Pro¹x")))

(define-public steam-pro1x
  (package
    (inherit (steam-for mesa-freedreno))
    (name "steam-pro1x")))

(define-public steam-pro1x-launcher
  (package
    (name "steam-pro1x-launcher")
    (version "0.1")
    (source (local-file (repository-file "device/steam") "pro1x-steam"
                        #:recursive? #t))
    (build-system copy-build-system)
    (arguments
     (list
      ;; pro1x-steam-game runs inside Steam's x86 container, with the
      ;; container's /bin/sh (through FEX): its shebang is put back below.
      #:install-plan #~'(("pro1x-steam" "bin/")
                         ("pro1x-steam-game" "share/pro1x-steam/"))
      #:phases
      #~(modify-phases %standard-phases
          (add-after 'patch-shebangs 'configure
            (lambda _
              (let ((bin (string-append #$output "/bin/pro1x-steam")))
                (substitute* bin
                  (("@GAME@")
                   (string-append #$output
                                  "/share/pro1x-steam/pro1x-steam-game")))
                (substitute* (string-append
                              #$output "/share/pro1x-steam/pro1x-steam-game")
                  (("^#!/gnu/store/[^ ]*/bin/sh") "#!/bin/sh"))
                (wrap-program bin
                  `("PATH" ":" prefix
                    ,(map (lambda (p) (string-append p "/bin"))
                          (list #$coreutils #$grep #$sed #$jq))))))))))
    (inputs (list bash-minimal coreutils grep jq sed))
    (home-page #f)
    (synopsis "Start Steam on the Pro¹x, with FEX tuned per game")
    ;; Steam is given at run time (PRO1X_STEAM_CLIENT): referenced from here,
    ;; an x86 package would stay ungrafted in this AArch64 one.
    (description "pro1x-steam starts steam-pro1x with lighter FEX and client
window settings, and runs each game through a launch-wrapper stand-in that
tunes FEX for it and logs whether it draws on the GPU and its frame rate.")
    (license license:agpl3+)))

(define* (steam-hangover-for #:key (hangover hangover)
                             (hodll "libwow64fex.dll"))
  "Return a Steam compatibility tool running Windows games in HANGOVER, with
HODLL as its 32-bit x86 backend unless HODLL is set.  It lands in
share/steam/compatibilitytools.d/hangover, for STEAM_EXTRA_COMPAT_TOOLS_PATHS."
  (package
    (name "steam-hangover")
    (version (package-version hangover))
    (source #f)
    (build-system trivial-build-system)
    (arguments
     (list
      #:modules '((guix build utils))
      #:builder
      #~(begin
          (use-modules (guix build utils))
          (let ((dir (string-append #$output
                                    "/share/steam/compatibilitytools.d/hangover")))
            (mkdir-p dir)
            (call-with-output-file (string-append dir "/compatibilitytool.vdf")
              (lambda (port)
                (display "\"compatibilitytools\"
{
  \"compat_tools\"
  {
    \"hangover\"
    {
      \"install_path\" \".\"
      \"display_name\" \"Hangover (ARM64 Wine)\"
      \"from_oslist\" \"windows\"
      \"to_oslist\" \"linux\"
    }
  }
}
" port)))
            ;; No runtime: Steam runs the script itself, in its container.
            (call-with-output-file (string-append dir "/toolmanifest.vdf")
              (lambda (port)
                (display "\"manifest\"
{
  \"version\" \"2\"
  \"commandline\" \"/hangover %verb%\"
}
" port)))
            ;; Steam calls it with a verb, then the game's command line.
            ;; The Steam runtime's x86 libraries are dropped: an ARM64 Wine
            ;; cannot load them.  Each game gets its own Wine prefix in
            ;; Steam's compatdata, and its Wine output in hangover.log there.
            (call-with-output-file (string-append dir "/hangover")
              (lambda (port)
                (format port "#!~a
verb=$1; shift
case $verb in
    run|waitforexitandrun) ;;
    *) exit 0 ;;
esac
unset LD_PRELOAD
# glibc loads libgcc_s by name for pthread_exit, and Steam's container has
# no ARM64 one: \"libgcc_s.so.1 must be installed for pthread_exit to work\",
# then Wine's exception handling failed (Balatro, 2026-12-02).
export LD_LIBRARY_PATH=~a/lib
export WINEPREFIX=\"${STEAM_COMPAT_DATA_PATH:?}/pfx\" HODLL=\"${HODLL:-~a}\"
~a -p \"$WINEPREFIX\"
~a \"$@\" > \"$STEAM_COMPAT_DATA_PATH/hangover.log\" 2>&1
rc=$?
[ \"$verb\" = waitforexitandrun ] && ~a -w
exit $rc
"
                        #$(file-append bash-minimal "/bin/sh")
                        #$gcc:lib
                        #$hodll
                        #$(file-append coreutils "/bin/mkdir")
                        #$(file-append hangover "/bin/wine")
                        #$(file-append hangover "/bin/wineserver"))))
            (chmod (string-append dir "/hangover") #o755)))))
    (home-page "https://github.com/AndreRH/hangover")
    (synopsis "Steam compatibility tool running Windows games in Hangover")
    (description "A Steam compatibility tool that runs Windows games in
Hangover, Wine for AArch64, instead of Proton.")
    (license license:agpl3+)))

(define-public steam-hangover
  (steam-hangover-for))
