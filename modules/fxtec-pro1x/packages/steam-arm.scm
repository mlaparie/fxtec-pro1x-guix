;;; fxtec-pro1x/packages/steam-arm.scm — Valve's native ARM64 Steam client
;;;
;;; Valve ships an AArch64 build of the Steam client (manifest
;;; "steam_client_linuxarm64" on client-update.steamstatic.com, made for the
;;; Steam Frame; Valve does not support it on other ARM Linux machines).  This
;;; module builds it the way nonguix builds the x86 one: a nonguix-container
;;; (nonguix's multiarch-container.scm) wrapping a client package, with an FHS
;;; union of AArch64 libraries instead of x86-64 and i686 ones.  It installs
;;; next to the x86 Steam (steam-pro1x, packages/steam.scm): its own command,
;;; desktop entry and sandbox home.
;;;
;;;   lse-emu              emulates the Armv8.1 LSE atomics that Valve's
;;;                        ARM64 binaries use inline; the Pro¹x's SM6115
;;;                        (Cortex-A73/A53, Armv8.0) has none and they die
;;;                        with SIGILL without it
;;;   steam-arm-client     Valve's bootstrap files and the script that seeds
;;;                        the Steam directory and starts the client with
;;;                        lse-emu preloaded
;;;   steam-arm-container  the client in nonguix's FHS container (command
;;;                        steam-arm-container), sandbox home
;;;                        ~/.local/share/guix-sandbox-home-arm64
;;;   steam-arm            the command steam-arm and the desktop entry
;;;                        "Steam (ARM)"; steam-arm --nested starts it in a
;;;                        Sway window of its own (a nested Sway)
;;;
;;; Where emulation runs:
;;; - lse-emu: in every process of the container (LD_PRELOAD, by its store
;;;   path), so in the client, steamwebhelper, Valve's runtime tools, and in
;;;   pressure-vessel's containers (Steam Linux Runtime 4 for arm64, Proton
;;;   for arm64), which get the store path through
;;;   PRESSURE_VESSEL_FILESYSTEMS_RO.  liblse_emu needs GLIBC_2.34 at most,
;;;   which the client's glibc (Guix's) and Steam Linux Runtime 4 (Debian 13)
;;;   have.  It patches a trapping instruction into a branch to an
;;;   emulation stub; CEF's sandboxed processes cannot read /proc/self/maps,
;;;   so their sites stay unpatched and trap on every use (thousands of
;;;   traps per second at the login window).  So CEF's sandbox is off when
;;;   lse-emu is active (-cef-disable-sandbox), unless
;;;   STEAM_ARM_CEF_SANDBOX=1.
;;; - x86-64 Linux games: the client downloads Valve's own FEX build as a
;;;   hidden compatibility tool ("fex", app 3127680, installed in
;;;   steamapps/common/FEX-Emu) and runs them through it (its log line
;;;   "adding FEX dependency", variable STEAM_COMPAT_FEX_CONFIG).  The
;;;   port's FEX (services/fex.scm) stays the binfmt_misc handler for x86
;;;   programs started directly, its closure shared through
;;;   GUIX_SANDBOX_EXTRA_SHARES: the fallback.
;;; - Windows games: Valve's Proton for arm64 ("Proton 11.0 (ARM64)",
;;;   "Proton Experimental (ARM64)": ARM64 Wine with FEX's ARM64EC and
;;;   WoW64 parts, on Steam Linux Runtime 4 for arm64), from the client's
;;;   Compatibility menu; and Hangover (services/hangover.scm), through
;;;   STEAM_EXTRA_COMPAT_TOOLS_PATHS as for the x86 Steam.
;;;
;;; Graphics: Guix's Mesa (freedreno, turnip) with TU_DEBUG=noconform, which
;;; makes turnip offer Vulkan 1.3 on the Adreno 610 (see packages/steam.scm;
;;; mesa-freedreno does the same by a patch).
;;;
;;; State (2026-12-08): see TODO.org, "Valve's native ARM64 client".  Without
;;; lse-emu, Valve's binaries end with SIGILL at once on the Pro¹x.  With it,
;;; the client updates itself and reaches its login window.  Valve's FEX,
;;; Proton for arm64 and Hangover under this client are untested.  Started
;;; directly in the Sway session, a test build ended the session twice on
;;; 2026-12-07 (cause unknown, not reproduced since); --nested avoids that
;;; risk.  Logged in since 2026-12-09.  2026-12-13: the first game install
;;; froze the client at its start (glibc found a corrupted heap in the
;;; client and aborted; Valve's crash handler then waited for malloc's lock
;;; forever), and its window died two minutes later ("Stalled cross-thread
;;; pipe"); cause of the corruption unknown.
;;; In libSDL3 of the web helper, LSE-Emu finds no room for its stubs
;;; ("no-arena"): six sites trap on every use.
;;;
;;; Valve's files are pinned by the hash in their names; Valve replaces them
;;; on each client update, so the URLs below go stale.  Their symbolic links
;;; are entries named with backslashes, which unzip extracts as plain files
;;; (fixed below).

(define-module (fxtec-pro1x packages steam-arm)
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
  #:use-module (gnu packages ssh)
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
  #:use-module (nonguix multiarch-container))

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
(define steam-arm-bootstrap
  (origin
    (method url-fetch)
    (uri "https://client-update.steamstatic.com/steam_linuxarm64.zip.8ea5134e47f09fa0112c21f401feed6c8c56f576")
    (file-name "steam_linuxarm64.zip")
    (sha256 (base32 "1vvpn4whrgn7p9z0hpv35cpyh5dxcpa12qvxn9d8wynghhcrva78"))))

(define steam-arm-bins
  (origin
    (method url-fetch)
    (uri "https://client-update.steamstatic.com/bins_linuxarm64_linuxarm64.zip.5448e08ec5f3a4f30d900208b18598c736b3d730")
    (file-name "bins_linuxarm64_linuxarm64.zip")
    (sha256 (base32 "045f7ymvgs887r31win4xlx26mik3w9cdh9dja8wypknqiyk81w4"))))

;; Valve's zips store the symbolic links under steamrtarm64/libs (libcurl.so
;; and friends) and two directories as entries named with backslashes, which
;; unzip creates as "steamrtarm64\libs\libcurl.so" beside the real tree.
;; Put the links where they belong; the client's crash reporter loads
;; libcurl.so from there.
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

(define-public steam-arm-client
  (package
    (name "steam-arm-client")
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
          (let ((seed (string-append #$output "/share/steam-arm/seed"))
                (bin (string-append #$output "/bin")))
            (mkdir-p seed)
            (with-directory-excursion seed
              (for-each (lambda (zip)
                          (invoke #$(file-append unzip "/bin/unzip") "-qo" zip))
                        (list #$steam-arm-bootstrap #$steam-arm-bins))
              #$fix-backslash-entries)
            (mkdir-p bin)
            ;; Runs inside the container: /bin/sh and /lib are the
            ;; container's.  The Steam directory is copied from the seed on
            ;; the first start; the client updates it from then on.
            (call-with-output-file (string-append bin "/steam-arm-client")
              (lambda (port)
                (format port "#!/bin/sh
root=\"${STEAM_ARM_ROOT:-$HOME/.local/share/Steam}\"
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
# Linux Runtime, Proton) get at the same path.  CEF's sandboxed processes
# cannot let it patch their sites, which then trap on every use: the
# sandbox is off unless STEAM_ARM_CEF_SANDBOX=1.
if ! grep -qw atomics /proc/cpuinfo; then
    export LSE_EMU=1 LSE_EMU_PATCH=\"${LSE_EMU_PATCH:-1}\"
    export LD_PRELOAD=\"~a/lib/liblse_emu.so${LD_PRELOAD:+:$LD_PRELOAD}\"
    export PRESSURE_VESSEL_FILESYSTEMS_RO=\"~a${PRESSURE_VESSEL_FILESYSTEMS_RO:+:$PRESSURE_VESSEL_FILESYSTEMS_RO}\"
    [ \"$STEAM_ARM_CEF_SANDBOX\" = 1 ] || set -- -cef-disable-sandbox \"$@\"
fi
# Vulkan 1.3 on the Adreno 610: turnip with multiview emulated.
export TU_DEBUG=\"${TU_DEBUG:-noconform}\"
export LD_LIBRARY_PATH=\"$root/steamrtarm64:$root/steamrtarm64/libs${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}\"
cd \"$root\" || exit 1
# Started from the desktop entry, the client's output (glibc's heap
# corruption messages, LSE-Emu's) would go nowhere: keep it in a log
# beside Valve's, with the previous run's.
if [ ! -t 2 ]; then
    mkdir -p logs
    [ -f logs/steam-arm-client.txt ] &&
        mv -f logs/steam-arm-client.txt logs/steam-arm-client.txt.previous
    exec > logs/steam-arm-client.txt 2>&1
fi
# After installing an update the client exits with 42 and expects to be
# started again (MAGIC_RESTART_EXITCODE in Valve's steam.sh).
while :; do
    ./steamrtarm64/steam \"$@\"
    rc=$?
    [ $rc -eq 42 ] || exit $rc
done
" seed #$lse-emu #$lse-emu)))
            (chmod (string-append bin "/steam-arm-client") #o755)))))
    (supported-systems '("aarch64-linux"))
    (home-page "https://store.steampowered.com")
    (synopsis "Valve's ARM64 Steam client, bootstrap files")
    (description "The bootstrap files of Valve's ARM64 Linux Steam client and
a script that installs them in the user's Steam directory and starts it.")
    (license (nonfree:nonfree
              "file:///share/steam-arm/seed/steam_subscriber_agreement.txt"))))

;; What Valve's ARM64 binaries link to (their DT_NEEDED entries, 2026-12-05
;; and 2026-12-08), on top of nonguix's x86 Steam libraries.  libcef and
;; SDL3 come with the client; Guix's SDL3 is a fallback.
(define steam-arm-extra-libs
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
    ;; libssh2 and libzstd for steamerrorreporter, which uploads crash
    ;; dumps to Valve ("libssh2.so.1: cannot open shared object file",
    ;; then libzstd.so.1, 2026-12-13).
    ("libssh2" ,libssh2)
    ("zstd" ,zstd "lib")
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

;; Guix's Mesa (nonguix's list has it): its AArch64 build has freedreno and
;; turnip, and is a substitute.
(define steam-arm-union
  (fhs-union (append (@@ (nongnu packages game-client) steam-client-libs)
                     steam-arm-extra-libs
                     fhs-min-libs)
             #:name "fhs-union-arm64"
             #:system "aarch64-linux"))

(define-public steam-arm-container
  (package
    (inherit
     (nonguix-container->package
      (nonguix-container
       (name "steam-arm-container")
       (wrap-package steam-arm-client)
       (run "/bin/steam-arm-client")
       ;; nonguix's container puts union64 at /lib64 and union32 at /lib;
       ;; an AArch64 system wants its loader and libraries at /lib, so both
       ;; are the same AArch64 union.
       (union64 steam-arm-union)
       (union32 steam-arm-union)
       ;; lse-emu's settings (LSE_EMU_STATS, LSE_EMU_LOG, LSE_EMU_PATCH=0),
       ;; turnip's and FEX's reach the container from the caller.
       (preserved-env '("^LSE_EMU" "^TU_DEBUG$" "^FEX_"))
       ;; Its own home: ~/.steam and ~/.local/share/Steam of the x86 Steam
       ;; stay untouched.
       (sandbox-home ".local/share/guix-sandbox-home-arm64")
       (description
        (make-ngc-description
         "Valve's ARM64 Linux Steam client, in an FHS container." "Steam")))))
    (supported-systems '("aarch64-linux"))))

(define-public steam-arm
  (package
    (name "steam-arm")
    (version (package-version steam-arm-client))
    (source #f)
    (build-system trivial-build-system)
    (arguments
     (list
      #:modules '((guix build utils))
      #:builder
      #~(begin
          (use-modules (guix build utils))
          (let ((bin (string-append #$output "/bin/steam-arm"))
                (apps (string-append #$output "/share/applications")))
            (mkdir-p (dirname bin))
            (call-with-output-file bin
              (lambda (port)
                (format port "#!~a
# steam-arm [--nested] [Steam options]: Valve's ARM64 Steam client.
# --nested (or STEAM_ARM_NESTED=1) starts it in a Sway of its own, running
# as a window of the session (Wayland backend, own Xwayland): the client's
# exits cannot reach the session's Sway.  Close it with Super+Shift+E
# inside that window.  Logs of the nested Sway in
# $XDG_RUNTIME_DIR/steam-arm-nested/.
PATH=~a/bin:~a/bin:~a/bin${PATH:+:$PATH}
container=~a/bin/steam-arm-container
# Steam's shared memory (/dev/shm/u<uid>-Shm_*, 25 MB each for the web
# helper's windows, and u<uid>-ValveIPCSharedObj-Steam) stays in /dev/shm,
# that is in RAM, when Steam ends: on 2026-12-13 the web helper made about
# 150 of them while the client shut down (3.7 GB, /dev/shm full), and a
# client started over a killed one's leftovers did the same and died with
# SIGBUS.  Remove them before and after a run, when no process of this
# user uses them; the x86 Steam uses the same names.
clean_shm() {
    u=$(id -u)
    if ! grep -qs \"/dev/shm/u$u-\" /proc/[0-9]*/maps &&
       ! ls -l /proc/[0-9]*/fd 2>/dev/null | grep -q \"/dev/shm/u$u-\"; then
        rm -f /dev/shm/u$u-Shm_* /dev/shm/u$u-ValveIPCSharedObj-*
    fi
}
clean_shm
# The x86 Steam's library, shared at its own path so that its games can be
# added in Settings > Storage instead of downloaded again; not while the
# x86 Steam runs (both would write its manifests).
x86=$HOME/.local/share/guix-sandbox-home/.local/share/Steam
if [ -d \"$x86/steamapps\" ]; then
    export GUIX_SANDBOX_EXTRA_SHARES=\"${GUIX_SANDBOX_EXTRA_SHARES:+$GUIX_SANDBOX_EXTRA_SHARES:}$x86\"
fi
case $1 in --nested) STEAM_ARM_NESTED=1; shift ;; esac
if [ \"$STEAM_ARM_NESTED\" != 1 ]; then
    \"$container\" \"$@\"
    rc=$?
    clean_shm
    exit $rc
fi

dir=${XDG_RUNTIME_DIR:-/tmp}/steam-arm-nested
mkdir -p \"$dir\"
rm -f \"$dir/env\"
cat > \"$dir/sway.conf\" <<EOF
xwayland enable
output * bg #000000 solid_color
default_border none
bindsym Mod4+Shift+e exit
exec env > $dir/env.tmp && mv $dir/env.tmp $dir/env
EOF
(unset SWAYSOCK I3SOCK DISPLAY LD_PRELOAD
 WLR_BACKENDS=wayland exec sway -c \"$dir/sway.conf\") > \"$dir/sway.log\" 2>&1 &
sway=$!
n=0
while [ ! -s \"$dir/env\" ]; do
    n=$((n + 1))
    if [ $n -gt 40 ] || ! kill -0 $sway 2>/dev/null; then
        echo \"steam-arm: the nested Sway did not start, see $dir/sway.log\" >&2
        exit 1
    fi
    sleep 0.25
done
get() { sed -n \"s/^$1=//p\" \"$dir/env\"; }
# Xwayland starts on the nested Sway's first X client; its DISPLAY is
# known from the start.
WAYLAND_DISPLAY=$(get WAYLAND_DISPLAY) DISPLAY=$(get DISPLAY) \\
    SWAYSOCK=$(get SWAYSOCK) \"$container\" \"$@\"
rc=$?
kill $sway 2>/dev/null
clean_shm
exit $rc
"
                        #$(file-append bash-minimal "/bin/sh")
                        #$coreutils #$grep #$sed
                        #$steam-arm-container)))
            (chmod bin #o755)
            (mkdir-p apps)
            (call-with-output-file (string-append apps "/steam-arm.desktop")
              (lambda (port)
                (format port "[Desktop Entry]
Name=Steam (ARM)
Comment=Valve's ARM64 Steam client
Exec=~a %U
Icon=steam
Terminal=false
Type=Application
Categories=Game;
" bin)))))))
    (inputs (list bash-minimal coreutils grep sed steam-arm-container))
    (supported-systems '("aarch64-linux"))
    (home-page "https://store.steampowered.com")
    (synopsis "Valve's ARM64 Steam client, for the Pro¹x")
    (description "The command @command{steam-arm} and a desktop entry for
Valve's ARM64 Linux Steam client, run in an FHS container with LSE atomics
emulated.  @code{steam-arm --nested} starts it in a nested Sway window.")
    (license (package-license steam-arm-client))))
