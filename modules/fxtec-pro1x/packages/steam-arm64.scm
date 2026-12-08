;;; fxtec-pro1x/packages/steam-arm64.scm — Valve's native ARM64 Steam client
;;;
;;; DRAFT, not used by any system or home configuration.  Valve ships an
;;; AArch64 build of the Steam client (manifest "steam_client_linuxarm64" on
;;; client-update.steamstatic.com, made for the Steam Frame; Valve does not
;;; support it on other ARM Linux machines).  This module builds it the way
;;; nonguix builds the x86 one: a nonguix-container (nonguix's
;;; multiarch-container.scm) wrapping a client package, with an FHS union of
;;; AArch64 libraries instead of x86-64 and i686 ones.
;;;
;;;   lse-emu              emulates the Armv8.1 LSE atomics that Valve's
;;;                        ARM64 binaries use inline; the Pro¹x's SM6115
;;;                        (Cortex-A73/A53, Armv8.0) has none and they die
;;;                        with SIGILL without it
;;;   steam-arm64-client   Valve's bootstrap files and a steam-arm64 script
;;;                        that seeds the Steam directory and starts the
;;;                        client with lse-emu preloaded
;;;   steam-arm64          the client in nonguix's FHS container, with its
;;;                        own sandbox home so the x86 Steam's data stays
;;;                        apart
;;;
;;; The extras of the x86 Steam carry over through the environment, which
;;; nonguix's wrapper passes on: STEAM_EXTRA_COMPAT_TOOLS_PATHS (Hangover,
;;; services/hangover.scm) and GUIX_SANDBOX_EXTRA_SHARES (FEX's and
;;; Hangover's closures, so x86 Linux games run through FEX's binfmt entry
;;; inside the container).  mesa-freedreno (Vulkan 1.3 on turnip) is the
;;; container's Mesa, built for AArch64 this time.
;;;
;;; State (2026-12-08): without lse-emu, Valve's ARM64 binaries end with
;;; SIGILL (exit 132) at once on the Pro¹x.  With it, a test build of
;;; steam-arm64-client (plain union, Guix's Mesa) updates itself and reaches
;;; the login window inside a nested Sway; the libraries it lacked then and
;;; the restart on exit 42 are in this file but not run yet.  Login not
;;; tried (see TODO.org).  Valve's files are pinned by the hash in their names; Valve
;;; replaces them on each client update, so the URLs below go stale.  Their
;;; symbolic links are entries named with backslashes, which unzip extracts
;;; as plain files; the client may fix them when it verifies its files.

(define-module (fxtec-pro1x packages steam-arm64)
  #:use-module (gnu packages base)
  #:use-module (gnu packages bash)
  #:use-module (gnu packages compression)
  #:use-module (gnu packages cups)
  #:use-module (gnu packages freedesktop)
  #:use-module (gnu packages gl)
  #:use-module (gnu packages glib)
  #:use-module (gnu packages gnome)
  #:use-module (gnu packages gtk)
  #:use-module (gnu packages ibus)
  #:use-module (gnu packages linux)
  #:use-module (gnu packages audio)
  #:use-module (gnu packages nss)
  #:use-module (gnu packages pulseaudio)
  #:use-module (gnu packages sdl)
  #:use-module (gnu packages video)
  #:use-module (gnu packages vulkan)
  #:use-module (gnu packages xdisorg)
  #:use-module (gnu packages xorg)
  #:use-module (guix build-system gnu)
  #:use-module (guix build-system trivial)
  #:use-module (guix download)
  #:use-module (guix gexp)
  #:use-module (guix git-download)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module ((nonguix licenses) #:prefix nonfree:)
  #:use-module (guix packages)
  #:use-module (guix utils)
  #:use-module (nonguix multiarch-container)
  #:use-module (fxtec-pro1x packages steam))

(define-public lse-emu
  (let ((commit "8bc9548ac6fd24a8d506b266b17ba8d0e71a9b01")
        (revision "0"))
    (package
      (name "lse-emu")
      (version (git-version "0" revision commit))
      (source
       (origin
         (method git-fetch)
         (uri (git-reference
               (url "https://github.com/SildurFX/LSE-Emu")
               (commit commit)))
         (file-name (git-file-name name version))
         (sha256
          (base32 "0fgy14d7hwyq0bm46ndsvv7y248lkzxkzza1m6vcbrh5jqmn8v4j"))))
      (build-system gnu-build-system)
      (arguments
       (list #:tests? #f                ; the tests need an LSE-less CPU
             #:make-flags #~(list (string-append "PREFIX=" #$output)
                                  (string-append "CC=" #$(cc-for-target)))
             #:phases #~(modify-phases %standard-phases
                          (delete 'configure))))
      (supported-systems '("aarch64-linux"))
      (home-page "https://github.com/SildurFX/LSE-Emu")
      (synopsis "Emulate Armv8.1 LSE atomics on Armv8.0 CPUs")
      (description "LSE-Emu is a library preloaded into programs built for
Armv8.1 or later.  It catches the SIGILL of each LSE atomic instruction,
performs it with load-exclusive and store-exclusive loops, and can patch
the site to branch to such a loop, so that later runs avoid the trap.  It
does nothing on CPUs that have LSE and unless @env{LSE_EMU} is set.")
      (license license:gpl3+))))

;; Valve's ARM64 bootstrap: steam.sh and friends, and the client binaries.
;; The client downloads the rest of its files (runtime, web helper, SDL3) on
;; its first start, as the x86 bootstrap does.
(define steam-arm64-bootstrap
  (origin
    (method url-fetch)
    (uri "https://client-update.steamstatic.com/steam_linuxarm64.zip.8ea5134e47f09fa0112c21f401feed6c8c56f576")
    (file-name "steam_linuxarm64.zip")
    (sha256 (base32 "1vvpn4whrgn7p9z0hpv35cpyh5dxcpa12qvxn9d8wynghhcrva78"))))

(define steam-arm64-bins
  (origin
    (method url-fetch)
    (uri "https://client-update.steamstatic.com/bins_linuxarm64_linuxarm64.zip.5448e08ec5f3a4f30d900208b18598c736b3d730")
    (file-name "bins_linuxarm64_linuxarm64.zip")
    (sha256 (base32 "045f7ymvgs887r31win4xlx26mik3w9cdh9dja8wypknqiyk81w4"))))

;; Valve's zips store the symbolic links under steamrtarm64/libs (libcurl.so
;; and friends) and two directories as entries named with backslashes, which
;; unzip creates as "steamrtarm64\libs\libcurl.so" beside the real tree.
;; Put the links where they belong; the client's crash reporter loads
;; libcurl.so from there.  Used in the seed directory by the builders below.
(define fix-backslash-entries
  #~(for-each (lambda (name)
                (let ((proper (string-map (lambda (c) (if (char=? c #\\) #\/ c))
                                          name)))
                  (if (eq? 'symlink (stat:type (lstat name)))
                      (let ((target (readlink name)))
                        (mkdir-p (dirname proper))
                        (when (file-exists? proper) (delete-file proper))
                        (symlink target proper)
                        (delete-file name))
                      (begin
                        (mkdir-p proper)
                        (delete-file-recursively name)))))
              (filter (lambda (name) (string-index name #\\))
                      (scandir "." (lambda (name)
                                     (not (member name '("." ".."))))))))

(define-public steam-arm64-client
  (package
    (name "steam-arm64-client")
    ;; The "version" of the steam_client_linuxarm64 manifest.
    (version "1794536281")
    (source #f)
    (build-system trivial-build-system)
    (arguments
     (list
      #:modules '((guix build utils))
      #:builder
      #~(begin
          (use-modules (guix build utils) (ice-9 ftw))
          (let ((seed (string-append #$output "/share/steam-arm64/seed"))
                (bin (string-append #$output "/bin")))
            (mkdir-p seed)
            (with-directory-excursion seed
              (for-each (lambda (zip)
                          (invoke #$(file-append unzip "/bin/unzip") "-qo" zip))
                        (list #$steam-arm64-bootstrap #$steam-arm64-bins))
              #$fix-backslash-entries)
            (mkdir-p bin)
            ;; Runs inside the container: /bin/sh and /lib64 are the
            ;; container's.  The Steam directory is copied from the seed on
            ;; the first start; the client updates it from then on.
            (call-with-output-file (string-append bin "/steam-arm64")
              (lambda (port)
                (format port "#!/bin/sh
root=\"${STEAM_ARM64_ROOT:-$HOME/.local/share/Steam}\"
if [ ! -x \"$root/steamrtarm64/steam\" ]; then
    mkdir -p \"$root\"
    cp -r --no-preserve=mode ~a/. \"$root\"/
    chmod +x \"$root\"/*.sh \"$root\"/steamrtarm64/*
fi
# steam.sh makes these links; the client refuses to start without
# ~/.steam/steam (\"Steam data link does not exist\").
mkdir -p \"$HOME/.steam\"
ln -sfn \"$root\" \"$HOME/.steam/steam\"
ln -sfn \"$root\" \"$HOME/.steam/root\"
# Valve's ARM64 binaries use Armv8.1 atomics inline.  The library is
# preloaded by its store path, which pressure-vessel's containers (Steam
# Linux Runtime, Proton) get at the same path.
if ! grep -qw atomics /proc/cpuinfo; then
    export LSE_EMU=1 LSE_EMU_PATCH=\"${LSE_EMU_PATCH:-1}\"
    export LD_PRELOAD=\"~a/lib/liblse_emu.so${LD_PRELOAD:+:$LD_PRELOAD}\"
    export PRESSURE_VESSEL_FILESYSTEMS_RO=\"~a${PRESSURE_VESSEL_FILESYSTEMS_RO:+:$PRESSURE_VESSEL_FILESYSTEMS_RO}\"
fi
export LD_LIBRARY_PATH=\"$root/steamrtarm64:$root/steamrtarm64/libs${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}\"
cd \"$root\" || exit 1
# After installing an update the client exits with 42 and expects to be
# started again (MAGIC_RESTART_EXITCODE in Valve's steam.sh).
while :; do
    ./steamrtarm64/steam \"$@\"
    rc=$?
    [ $rc -eq 42 ] || exit $rc
done
" seed #$lse-emu #$lse-emu)))
            (chmod (string-append bin "/steam-arm64") #o755)))))
    (supported-systems '("aarch64-linux"))
    (home-page "https://store.steampowered.com")
    (synopsis "Valve's ARM64 Steam client, bootstrap files")
    (description "The bootstrap files of Valve's ARM64 Linux Steam client and
a script that installs them in the user's Steam directory and starts it.")
    (license (nonfree:nonfree
              "file:///share/steam-arm64/seed/steam_subscriber_agreement.txt"))))

;; What Valve's ARM64 binaries link to (their DT_NEEDED entries, 2026-12-05),
;; on top of nonguix's x86 Steam libraries.  libcef and SDL3 come with the
;; client; Guix's SDL3 is a fallback.
(define steam-arm64-extra-libs
  `(("alsa-lib" ,alsa-lib)
    ("ibus" ,ibus)
    ("gtk+-2" ,gtk+-2)
    ("libappindicator" ,libappindicator)
    ;; libcups for libcef (steamwebhelper), libSM and libICE for vgui2_s,
    ;; SDL2 for gldriverquery: needed by client 1794536281 (2026-12-08).
    ("cups-minimal" ,cups-minimal)
    ("libice" ,libice)
    ("libsm" ,libsm)
    ("sdl2" ,sdl2)
    ("libdrm" ,libdrm)
    ("libnm" ,network-manager)
    ("libx11" ,libx11)
    ("libxcomposite" ,libxcomposite)
    ("libxdamage" ,libxdamage)
    ("libxext" ,libxext)
    ("libxfixes" ,libxfixes)
    ("libxi" ,libxi)
    ("libxrandr" ,libxrandr)
    ("libxrender" ,libxrender)
    ("libxtst" ,libxtst)
    ("nss" ,nss)
    ("openal" ,openal)
    ("pipewire" ,pipewire)
    ("pulseaudio" ,pulseaudio)
    ("sdl3" ,sdl3)
    ("sdl3-image" ,sdl3-image)
    ("sdl3-ttf" ,sdl3-ttf)
    ("vulkan-loader" ,vulkan-loader)))

(define steam-arm64-libs
  (modify-inputs (append (@@ (nongnu packages game-client) steam-client-libs)
                         steam-arm64-extra-libs
                         fhs-min-libs)
    (replace "mesa" mesa-freedreno)))

(define steam-arm64-union
  (fhs-union steam-arm64-libs
             #:name "fhs-union-arm64"
             #:system "aarch64-linux"))

(define-public steam-arm64-container
  (nonguix-container
   (name "steam-arm64")
   (wrap-package steam-arm64-client)
   (run "/bin/steam-arm64")
   ;; nonguix's container puts union64 at /lib64 and union32 at /lib; an
   ;; AArch64 system wants its loader and libraries at /lib, so both are
   ;; the same AArch64 union.
   (union64 steam-arm64-union)
   (union32 steam-arm64-union)
   ;; LSE_EMU_STATS, LSE_EMU_LOG, LSE_EMU_SKIP and LSE_EMU_PATCH=0 reach
   ;; lse-emu from the caller's environment.
   (preserved-env '("^LSE_EMU"))
   ;; Its own home: ~/.steam and ~/.local/share/Steam of the x86 Steam
   ;; stay untouched.
   (sandbox-home ".local/share/guix-sandbox-home-arm64")
   (description
    (make-ngc-description
     "Valve's ARM64 Linux Steam client, in an FHS container." "Steam"))))

(define-public steam-arm64
  (nonguix-container->package steam-arm64-container))

;;; steam-arm64-plain: the same client and container with nothing of this
;;; port's: Guix's own Mesa, no lse-emu, no Hangover or FEX shares.  It
;;; answers whether Valve's ARM64 client runs on an Armv8.0 CPU as is.  Its
;;; command is steam-arm64-plain and its sandbox home is its own, so it
;;; leaves the x86 Steam and steam-arm64 alone.
;;;
;;; State (2026-12-05): see TODO.org, "Valve's native ARM64 client".

(define-public steam-arm64-plain-client
  (package
    (inherit steam-arm64-client)
    (name "steam-arm64-plain-client")
    (arguments
     (list
      #:modules '((guix build utils))
      #:builder
      #~(begin
          (use-modules (guix build utils) (ice-9 ftw))
          (let ((seed (string-append #$output "/share/steam-arm64/seed"))
                (bin (string-append #$output "/bin")))
            (mkdir-p seed)
            (with-directory-excursion seed
              (for-each (lambda (zip)
                          (invoke #$(file-append unzip "/bin/unzip") "-qo" zip))
                        (list #$steam-arm64-bootstrap #$steam-arm64-bins))
              #$fix-backslash-entries)
            (mkdir-p bin)
            (call-with-output-file (string-append bin "/steam-arm64-plain")
              (lambda (port)
                (format port "#!/bin/sh
root=\"${STEAM_ARM64_ROOT:-$HOME/.local/share/Steam}\"
if [ ! -x \"$root/steamrtarm64/steam\" ]; then
    mkdir -p \"$root\"
    cp -r --no-preserve=mode ~a/. \"$root\"/
    chmod +x \"$root\"/*.sh \"$root\"/steamrtarm64/*
fi
# steam.sh makes these links; the client refuses to start without
# ~/.steam/steam (\"Steam data link does not exist\").
mkdir -p \"$HOME/.steam\"
ln -sfn \"$root\" \"$HOME/.steam/steam\"
ln -sfn \"$root\" \"$HOME/.steam/root\"
export LD_LIBRARY_PATH=\"$root/steamrtarm64:$root/steamrtarm64/libs${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}\"
cd \"$root\" || exit 1
# After installing an update the client exits with 42 and expects to be
# started again (MAGIC_RESTART_EXITCODE in Valve's steam.sh).
while :; do
    ./steamrtarm64/steam \"$@\"
    rc=$?
    [ $rc -eq 42 ] || exit $rc
done
" seed)))
            (chmod (string-append bin "/steam-arm64-plain") #o755)))))
    (synopsis "Valve's ARM64 Steam client, bootstrap files, unmodified")))

(define steam-arm64-plain-union
  (fhs-union (append (@@ (nongnu packages game-client) steam-client-libs)
                     steam-arm64-extra-libs
                     fhs-min-libs)
             #:name "fhs-union-arm64-plain"
             #:system "aarch64-linux"))

(define-public steam-arm64-plain-container
  (nonguix-container
   (name "steam-arm64-plain")
   (wrap-package steam-arm64-plain-client)
   (run "/bin/steam-arm64-plain")
   (union64 steam-arm64-plain-union)
   (union32 steam-arm64-plain-union)
   (sandbox-home ".local/share/guix-sandbox-home-arm64-plain")
   (description
    (make-ngc-description
     "Valve's ARM64 Linux Steam client, unmodified, in an FHS container."
     "Steam"))))

(define-public steam-arm64-plain
  (nonguix-container->package steam-arm64-plain-container))
