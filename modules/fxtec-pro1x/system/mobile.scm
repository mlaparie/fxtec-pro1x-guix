;;; fxtec-pro1x/system/mobile.scm — the Pro¹x mobile system (Phosh, Sway, Sxmo)
;;;
;;; pro1x-mobile-operating-system returns the operating system the port
;;; ships; systems/mobile.scm and the users' own configurations build on it
;;; (operating-system (inherit (pro1x-mobile-operating-system …)) …), so
;;; guix pull brings the port's changes to customised systems too.
;;;
;;; ROOT-SSH-KEYS: public key files root may log in with, for guix deploy
;;; (scripts/deploy.sh); empty: no root SSH login.  See
;;; (fxtec-pro1x system common) for the key and /etc/guix/config.scm.
;;;
;;; Session selection: greetd + tuigreet on VT1
;;;   • Phosh   — phoc-pro1x compositor + phosh-pro1x shell
;;;   • Sxmo    — sway/Wayland via sxmo_swayinit.sh (sxmo-utils)
;;;   • Sway    — bare sway + foot (manual fallback; see README)
;;;
;;; Includes:
;;;   • Camera stack (libcamera-pro1x, cameractrl)
;;;   • ADSP sensors (accelerometer for auto-rotate, proximity, ALS)
;;;   • IceCat browser, GNOME Console, foot terminal, sway

(define-module (fxtec-pro1x system mobile)
  #:export (pro1x-mobile-operating-system))

(use-modules (gnu)
             (fxtec-pro1x system common)
             (guix gexp)
             (fxtec-pro1x packages audio)   ; libcallaudio/pro1x
             (fxtec-pro1x packages cast)
             (fxtec-pro1x packages wl-cast)
             (fxtec-pro1x packages bootloader)
             (gnu packages bash)
             (gnu packages fonts)
             (ice-9 match)
             (gnu packages admin)
             (gnu packages glib)
             (gnu packages base)
             (gnu packages gnome)
             (gnu packages libcanberra)    ; sound-theme-freedesktop
             (gnu packages librewolf)
             (gnu packages linux)
             (gnu packages networking)
             (gnu packages ntp)
             (gnu packages ssh)
             (gnu packages freedesktop)    ; libqmi, libqrtr-glib
             (gnu packages gstreamer)      ; gst-plugins-bad
             (gnu packages telephony)      ; libcallaudio (callaudiod)
             (gnu packages version-control)
             (gnu packages vim)
             (gnu packages rsync)
             (gnu packages messaging)
             (gnu packages gnuzilla)
             (gnu packages terminals)
             (gnu packages image)          ; grim, slurp
             (gnu packages music)          ; playerctl
             (gnu packages rust-apps)      ; i3status-rust
             (gnu packages web)            ; jq
             (gnu packages xdisorg)        ; wl-clipboard
             (gnu packages web-browsers)
             (gnu packages emacs)
             (gnu packages video)
             (gnu packages window-management)
             (nongnu packages linux)
             (gnu services avahi)           ; avahi-service-type
             (gnu services base)
             (gnu services dbus)
             (gnu services desktop)
             (gnu services xorg)            ; screen-locker-service-type
             (gnu services networking)
             (gnu services shepherd)
             (gnu services ssh)
             (gnu system accounts)
             (gnu system file-systems)
             (fxtec-pro1x packages firmware)
             (fxtec-pro1x packages fingerprint)
             (fxtec-pro1x packages gnss)
             (fxtec-pro1x packages kernel)
             (fxtec-pro1x packages misc)
             (fxtec-pro1x packages sxmo)
             (fxtec-pro1x services audio)
             (fxtec-pro1x services boot)
             (fxtec-pro1x services fde)
             (fxtec-pro1x services channels)
             (fxtec-pro1x services camera)
             (fxtec-pro1x services hardware)
             (fxtec-pro1x services snapshots)
             (fxtec-pro1x services keyboard)
             (fxtec-pro1x services modem)
             (fxtec-pro1x services sensors)
             (fxtec-pro1x services fingerprint)
             (fxtec-pro1x services geoclue)
             (fxtec-pro1x services waydroid)
             ;; Add (fxtec-pro1x services usb-video), (fxtec-pro1x services
             ;; fex) or (fxtec-pro1x services hangover) with its service
             ;; below.
             (fxtec-pro1x services usb-network))

;; Keyboard slider in Phosh: landscape while the keyboard is out.  Phosh
;; does not know SW_KEYPAD_SLIDE (gpio-keys, /dev/input/pro1x-slider, group
;; input), so with auto-rotation it also rotated with the keyboard out
;; (author, 2026-10-30).  On slide-out: remember the user's orientation
;; lock, lock, and turn the panel to landscape (transform 270: with 90,
;; as in Sway's config, Phosh came out upside down, author 2026-10-30);
;; Phosh leaves the transform alone while locked.  The on-screen keyboard
;; is turned off too while the keyboard is out (author).  On slide-in:
;; restore both remembered settings, so auto-rotation and the on-screen
;; keyboard come back if they were on.
(define phosh-pro1x-slider
  (program-file "phosh-pro1x-slider"
    #~(begin
        (use-modules (ice-9 binary-ports)
                     (ice-9 match)
                     (ice-9 popen)
                     (ice-9 rdelim)
                     (rnrs bytevectors))

        (define slider "/dev/input/pro1x-slider")
        (define gsettings (string-append #$glib:bin "/bin/gsettings"))
        (define schema "org.gnome.settings-daemon.peripherals.touchscreen")
        (define osk-schema "org.gnome.desktop.a11y.applications")

        (define (slider-open?)
          ;; `evtest --query' exits with 10 when the switch is set.
          (= 10 (status:exit-val
                 (system* #$(file-append evtest "/bin/evtest") "--query"
                          slider "EV_SW" "SW_KEYPAD_SLIDE"))))

        (define (setting schema key)
          (let* ((port (open-pipe* OPEN_READ gsettings "get" schema key))
                 (value (read-line port)))
            (close-pipe port)
            (if (eof-object? value) "false" value)))

        (define (set-setting! schema key value)
          (system* gsettings "set" schema key value))

        ;; SAVED: (orientation-lock . screen-keyboard-enabled) before
        ;; slide-out.
        (define (slid-out! saved)
          (let ((saved (or saved
                           (cons (setting schema "orientation-lock")
                                 (setting osk-schema
                                          "screen-keyboard-enabled")))))
            (set-setting! schema "orientation-lock" "true")
            (set-setting! osk-schema "screen-keyboard-enabled" "false")
            (system* #$(file-append wlr-randr "/bin/wlr-randr")
                     "--output" "DSI-1" "--transform" "270")
            saved))

        ;; With the rotation lock on (the default, phosh-pro1x's schema
        ;; override), closing the keyboard goes back to portrait: the lock
        ;; would otherwise keep the keyboard landscape (author, 2026-10-30).
        (define (slid-in! saved)
          (match saved
            ((lock . osk)
             (set-setting! schema "orientation-lock" lock)
             (set-setting! osk-schema "screen-keyboard-enabled" osk))
            (#f #t))
          (when (string=? (setting schema "orientation-lock") "true")
            (system* #$(file-append wlr-randr "/bin/wlr-randr")
                     "--output" "DSI-1" "--transform" "normal"))
          #f)

        ;; Let the shell start before the first change.
        (sleep 3)
        (let ((port (open-input-file slider #:binary #t)))
          (setvbuf port 'none)
          ;; SAVED: the user's settings before slide-out, #f while slid in.
          (let loop ((saved (if (slider-open?) (slid-out! #f) #f)))
            ;; struct input_event on aarch64: 16-byte timeval, u16 type,
            ;; u16 code, s32 value.  EV_SW 5, SW_KEYPAD_SLIDE 10.
            (let ((event (get-bytevector-n port 24)))
              (if (and (bytevector? event)
                       (= 5 (bytevector-u16-native-ref event 16))
                       (= 10 (bytevector-u16-native-ref event 18)))
                  (loop (if (= 1 (bytevector-s32-native-ref event 20))
                            (slid-out! saved)
                            (slid-in! saved)))
                  (loop saved))))))))

;; What phoc starts: gsd-media-keys, gsd-rfkill, mmsd-tng, the on-screen
;; keyboard, the MMS reminder, the slider helper, the idle dimmer, then the
;; shell.  Phosh does not
;; handle the volume keys itself; in GNOME sessions gnome-session starts
;; gnome-settings-daemon's media-keys helper, which grabs them through
;; Phosh.  Without it the volume keys did nothing (tested on the phone,
;; 2026-10-29: they work with it).  Its logind and session-manager
;; warnings are harmless.
(define phosh-pro1x-shell
  (program-file "phosh-pro1x-shell"
    #~(begin
        (when (zero? (primitive-fork))
          (setsid)
          (execl #$(file-append gnome-settings-daemon
                                "/libexec/gsd-media-keys")
                 "gsd-media-keys"))
        ;; gsd-rfkill: Phosh's Bluetooth tile and GNOME Settings' Bluetooth
        ;; panel get the radios' state from it (org.gnome.SettingsDaemon.
        ;; Rfkill); without it Bluetooth looked off and could not be used
        ;; from the UI although BlueZ worked (scan found devices).
        (when (zero? (primitive-fork))
          (setsid)
          (execl #$(file-append gnome-settings-daemon "/libexec/gsd-rfkill")
                 "gsd-rfkill"))
        ;; mmsd-tng: MMS for Chatty (no D-Bus activation file of its own).
        (when (zero? (primitive-fork))
          (setsid)
          (execl #$(file-append mmsd-tng "/bin/mmsdtng") "mmsdtng"))
        ;; On-screen keyboard (sm.puri.OSK0); gnome-session would start it
        ;; from sm.puri.OSK0.desktop.
        (when (zero? (primitive-fork))
          (setsid)
          (execl #$(file-append stevia "/bin/phosh-osk-stevia")
                 "phosh-osk-stevia" "--allow-replacement"))
        ;; Android at login, if config.scm's waydroid-configuration says so
        ;; (pro1x-waydroid comes with the Sway session's scripts).
        (when (zero? (primitive-fork))
          (setsid)
          (execl "/run/current-system/profile/bin/pro1x-waydroid"
                 "pro1x-waydroid" "autostart"))
        ;; Reminds about waiting MMS; the "Fetch MMS" launcher fetches them.
        (when (zero? (primitive-fork))
          (setsid)
          (execl #$(file-append pro1x-mms-fetch "/bin/pro1x-mms-fetch")
                 "pro1x-mms-fetch"))
        (when (zero? (primitive-fork))
          (setsid)
          (execl #$phosh-pro1x-slider "phosh-pro1x-slider"))
        ;; Dim the panel when idle (/etc/pro1x/dim.conf, from config.scm);
        ;; Phosh only blanks (dimming is gnome-settings-daemon's power
        ;; plugin, which needs logind).  Phosh still blanks after its own
        ;; delay.
        (when (zero? (primitive-fork))
          (setsid)
          (execl #$(file-append pro1x-sway-config "/bin/pro1x-idle")
                 "pro1x-idle"))
        ;; phosh 0.56 installs the shell in libexec; bin/phosh-session
        ;; wants gnome-session.
        (execl #$(file-append phosh-pro1x "/libexec/phosh") "phosh"))))

;; Phosh session launch script for greetd.  Uses absolute store paths so it
;; works regardless of PATH at session startup.
(define phosh-pro1x-session
  (program-file "start-phosh-pro1x"
    #~(begin
        (setenv "WLR_BACKENDS" "drm,libinput")
        ;; ~/.XCompose for cedilla? (pro1x-keyboard-configuration).
        #$%pro1x-xcompose-link
        (setenv "MOZ_ENABLE_WAYLAND" "1")
        ;; Upstream's session file has DesktopNames=Phosh;GNOME; which
        ;; greetd does not turn into XDG_CURRENT_DESKTOP.  Without it GNOME
        ;; Settings (OnlyShowIn=GNOME) is hidden and does not start.
        (setenv "XDG_CURRENT_DESKTOP" "Phosh:GNOME")
        ;; Phosh offers Log Out only when a display manager started it;
        ;; greetd is one.  Log Out then quits Phosh (its patch), and
        ;; greetd shows the greeter again.
        (setenv "GDMSESSION" "phosh")
        (let ((d (getenv "XDG_DATA_DIRS")))
          (setenv "XDG_DATA_DIRS"
                  (string-append "/run/current-system/profile/share"
                                 (if d (string-append ":" d) "")
                                 ;; Flatpak apps, user and system, when there
                                 ;; are any: Guix's ~/.bash_profile resets
                                 ;; XDG_DATA_DIRS after flatpak's profile.d
                                 ;; script, so launchers did not list them.
                                 ":" (or (getenv "HOME") "")
                                 "/.local/share/flatpak/exports/share"
                                 ":/var/lib/flatpak/exports/share")))
        ;; greetd's pam_mount creates /run/user/UID; fall back just in case.
        (unless (getenv "XDG_RUNTIME_DIR")
          (setenv "XDG_RUNTIME_DIR"
                  (string-append "/run/user/" (number->string (getuid)))))
        ;; ~/Pictures, ~/Music, ... and ~/.config/user-dirs.dirs, where
        ;; missing: Snapshot could not save ("Could not find
        ;; XDG_PICTURES_DIR").  Desktop sessions run this at login.
        (system* #$(file-append xdg-user-dirs "/bin/xdg-user-dirs-update"))
        ;; Keep the session's output (greetd discards it): /tmp/phosh-UID.log.
        (let ((log (open-file (string-append "/tmp/phosh-"
                                             (number->string (getuid))
                                             ".log")
                              "w")))
          (dup2 (fileno log) 1)
          (dup2 (fileno log) 2))
        (execl #$(file-append dbus "/bin/dbus-run-session")
               "dbus-run-session" "--"
               ;; PipeWire, WirePlumber, pipewire-pulse for the session.
               #$pro1x-audio-session
               #$(file-append phoc-pro1x "/bin/phoc")
               "-S" "-C"
               ;; The user's phoc.ini if there is one (scale), else ours.
               (let ((own (string-append (getenv "HOME")
                                         "/.config/phoc/phoc.ini")))
                 (if (file-exists? own) own "/etc/phoc.ini"))
               "-E"
               #$phosh-pro1x-shell))))

;; Sxmo on sway, for greetd.  Logs to /tmp/sxmo-UID.log (greetd discards
;; session output).  Sxmo also needs superd, its user service manager, not
;; packaged yet: its start hook waits for `superctl status' (TODO.org).
;; Same session bus and audio as the Sway session (Sxmo would start
;; PipeWire through superd); the device settings come from
;; /etc/sway/config.d/pro1x.conf, which Sxmo's sway template includes.
(define sxmo-session
  (program-file "start-sxmo"
    #~(begin
        (setenv "WLR_BACKENDS" "drm,libinput")
        ;; ~/.XCompose for cedilla? (pro1x-keyboard-configuration).
        #$%pro1x-xcompose-link
        (let ((d (getenv "XDG_DATA_DIRS")))
          (setenv "XDG_DATA_DIRS"
                  (string-append "/run/current-system/profile/share"
                                 (if d (string-append ":" d) "")
                                 ;; Flatpak apps, user and system, when there
                                 ;; are any: Guix's ~/.bash_profile resets
                                 ;; XDG_DATA_DIRS after flatpak's profile.d
                                 ;; script, so launchers did not list them.
                                 ":" (or (getenv "HOME") "")
                                 "/.local/share/flatpak/exports/share"
                                 ":/var/lib/flatpak/exports/share")))
        (unless (getenv "XDG_RUNTIME_DIR")
          (setenv "XDG_RUNTIME_DIR"
                  (string-append "/run/user/" (number->string (getuid)))))
        ;; ~/Pictures, ~/Music, ... and ~/.config/user-dirs.dirs, where
        ;; missing: Snapshot could not save ("Could not find
        ;; XDG_PICTURES_DIR").  Desktop sessions run this at login.
        (system* #$(file-append xdg-user-dirs "/bin/xdg-user-dirs-update"))
        (let ((log (open-file (string-append "/tmp/sxmo-"
                                             (number->string (getuid))
                                             ".log")
                              "w")))
          (dup2 (fileno log) 1)
          (dup2 (fileno log) 2))
        (execl #$(file-append dbus "/bin/dbus-run-session")
               "dbus-run-session" "--"
               #$pro1x-audio-session
               #$(file-append sxmo-utils "/bin/sxmo_swayinit.sh")))))

;; Sway session for greetd: SWAY is swayfx (the "1 Sway" session); FLAVOUR,
;; in PRO1X_SWAY, picks the effects file the port's config includes.  A plain
;; sway session, for comparing speed (2026-10-31), was dropped on 2026-11-06:
;; the comparison was done, and Phosh is the fallback.
;; ── Greeter ─────────────────────────────────────────────────────────────
;; tuigreet's arguments, for the console and for the Sway greeter.  A gexp:
;; the greeting reads the running kernel when tuigreet starts.
(define %tuigreet-arguments
  #~(list "--time"
          "--asterisks"
          ;; Running kernel, read when tuigreet starts.
          "--greeting"
          (string-append "GNU Guix System on the F(x)tec Pro¹x"
                         " · Linux "
                         (utsname:release (uname))
                         " (tty1)")
          ;; Named colours map to the Dracula console
          ;; palette set by pro1x-console-font.
          "--theme"
          (string-append
           "border=magenta;text=cyan;prompt=green;"
           "time=red;action=blue;button=yellow;"
           "container=black;input=red")
          "--remember"
          "--remember-user-session"
          ;; F12 power menu; sudoers allows exactly these.
          "--power-shutdown"
          "/run/privileged/bin/sudo /run/current-system/profile/sbin/halt"
          "--power-reboot"
          "/run/privileged/bin/sudo /run/current-system/profile/sbin/reboot"
          "--sessions" "/etc/wayland-sessions"
          ;; No logind here: without LIBSEAT_BACKEND
          ;; libseat fails ("Unable to create seat:
          ;; Function not implemented") and every
          ;; session exits at once.
          "--session-wrapper"
          (string-append
           #$(file-append coreutils "/bin/env")
           " LIBSEAT_BACKEND=seatd "
           #$(file-append bash "/bin/bash") " -lc")))

;; tuigreet on the text console (VT1).
(define tuigreet-console
  (program-file "tuigreet-console"
    #~(apply execl #$(file-append tuigreet "/bin/tuigreet") "tuigreet"
             #$%tuigreet-arguments)))

;; Inside the Sway greeter: stevia shown once foot has the focus, tuigreet
;; in foot, then a note that tuigreet finished (pro1x-greeter: a login, not
;; a broken greeter) and Sway told to quit.
(define pro1x-greeter-session
  (program-file "pro1x-greeter-session"
    #~(begin
        (when (zero? (primitive-fork))
          (sleep 2)
          (system* (string-append #$glib:bin "/bin/gdbus") "call" "--session"
                   "--dest" "sm.puri.OSK0" "--object-path" "/sm/puri/OSK0"
                   "--method" "sm.puri.OSK0.SetVisible" "true")
          (primitive-_exit 0))
        (system* #$(file-append foot "/bin/foot") "--app-id=greeter"
                 "-o" "font=Iosevka Term:size=11"
                 "-e" #$tuigreet-console)
        (call-with-output-file (string-append (getenv "HOME") "/tuigreet.status")
          (lambda (port) (display "done\n" port)))
        (execl #$(file-append sway/pro1x "/bin/swaymsg") "swaymsg" "exit"))))

;; The Sway greeter's config: tuigreet in foot (the only window), stevia for it
;; (portrait: the keyboard is closed).  Sway quits when tuigreet does.
(define pro1x-greeter-sway-config
  (mixed-text-file "pro1x-greeter-sway.conf" "\
output DSI-1 scale 2 transform normal bg #282a36 solid_color
input type:touch map_to_output DSI-1
default_border none
seat * hide_cursor 1
# XWayland here would leave /tmp/.X11-unix owned by the greeter, and the
# session's Sway refuses that directory.
xwayland disable
# Not fullscreen: Sway hides the top layer, stevia, over a fullscreen
# window.  The only tiled window fills the screen anyway, above stevia.
# stevia (pro1x-greeter lets it show: screen-keyboard-enabled).
exec " stevia "/bin/phosh-osk-stevia
# tuigreet in foot, then Sway quits (a separate program: Sway splits its
# commands at semicolons).
exec " pro1x-greeter-session "
"))

;; greetd's greeter: with the hardware keyboard closed, a minimal Sway with
;; tuigreet in foot and stevia, so the password can be typed on screen
;; (author, 2026-11-01); with it slid out, tuigreet on the console.  If
;; that Sway fails (quits within 10 s without tuigreet having finished),
;; tuigreet on the console all the same, so a broken greeter never locks
;; anyone out.  Environment as Guix's Sway greeters (make-greetd-sway-greeter-
;; command): home and runtime directory under /tmp; a session bus and a
;; keyfile GSettings backend for stevia.  Output: /tmp/.greeter-home/sway.log.
(define pro1x-greeter
  (program-file "pro1x-greeter"
    (with-imported-modules '((guix build utils))
      #~(begin
          (use-modules (guix build utils))
          (define (console)
            (execl #$tuigreet-console "tuigreet-console"))
          ;; evtest --query exits with 10 while the keyboard is slid out.
          (when (= 10 (status:exit-val
                       (system* #$(file-append evtest "/bin/evtest") "--query"
                                "/dev/input/pro1x-slider" "EV_SW"
                                "SW_KEYPAD_SLIDE")))
            (console))
          (let* ((user (getpwnam (getenv "USER")))
                 (home "/tmp/.greeter-home")
                 (run (string-append home "/run"))
                 (status-file (string-append home "/tuigreet.status")))
            (for-each (lambda (d)
                        (mkdir-p d)
                        (chown d (passwd:uid user) (passwd:gid user))
                        (chmod d #o700))
                      (list home run (string-append home "/config")))
            (false-if-exception (delete-file status-file))
            (setenv "HOME" home)
            (setenv "XDG_RUNTIME_DIR" run)
            (setenv "XDG_CONFIG_HOME" (string-append home "/config"))
            (setenv "XDG_DATA_DIRS" "/run/current-system/profile/share")
            ;; stevia may show for text fields: screen-keyboard-enabled,
            ;; in the keyfile backend's file (pro1x-osk-slider sets it with
            ;; gsettings in the session).
            (let ((dir (string-append home "/config/glib-2.0/settings")))
              (mkdir-p dir)
              (call-with-output-file (string-append dir "/keyfile")
                (lambda (port)
                  (display "[org/gnome/desktop/a11y/applications]
screen-keyboard-enabled=true
" port)))
              (for-each (lambda (d) (chown d (passwd:uid user) (passwd:gid user)))
                        (list (string-append home "/config/glib-2.0") dir
                              (string-append dir "/keyfile"))))
            (setenv "GSETTINGS_BACKEND" "keyfile")
            (setenv "LIBSEAT_BACKEND" "seatd")
            (setenv "WLR_BACKENDS" "drm,libinput")
            (let ((start (current-time))
                  (pid (primitive-fork)))
              (when (zero? pid)
                (let ((log (open-file (string-append home "/sway.log") "w")))
                  (dup2 (fileno log) 1)
                  (dup2 (fileno log) 2))
                (execl #$(file-append dbus "/bin/dbus-run-session")
                       "dbus-run-session" "--"
                       #$(file-append sway/pro1x "/bin/sway")
                       "-c" #$pro1x-greeter-sway-config))
              (waitpid pid)
              ;; tuigreet never finished, and quickly: Sway or foot is
              ;; broken; the console.  (Otherwise greetd starts the
              ;; session, or this greeter again.)
              (if (and (not (file-exists? status-file))
                       (< (- (current-time) start) 10))
                  (console)
                  (exit 0))))))))

(define (make-sway-session name sway flavour)
  (program-file name
    #~(begin
        (setenv "PRO1X_SWAY" #$flavour)
        (setenv "WLR_BACKENDS" "drm,libinput")
        ;; ~/.XCompose for cedilla? (pro1x-keyboard-configuration).
        #$%pro1x-xcompose-link
        (setenv "MOZ_ENABLE_WAYLAND" "1")
        ;; XWayland sets DISPLAY.  These toolkits could then pick X11, so
        ;; they try Wayland first and keep X11 for apps without it.
        (setenv "ELECTRON_OZONE_PLATFORM_HINT" "auto")
        (setenv "QT_QPA_PLATFORM" "wayland;xcb")
        (setenv "SDL_VIDEODRIVER" "wayland,x11")
        ;; xdg-desktop-portal picks its back ends by desktop name
        ;; (sway-portals.conf, pro1x-sway-config); without one, libadwaita
        ;; apps got no colour scheme and stayed light (Calls, Chatty).
        (setenv "XDG_CURRENT_DESKTOP" "sway")
        (let ((d (getenv "XDG_DATA_DIRS")))
          (setenv "XDG_DATA_DIRS"
                  (string-append "/run/current-system/profile/share"
                                 (if d (string-append ":" d) "")
                                 ;; Flatpak apps, user and system, when there
                                 ;; are any: Guix's ~/.bash_profile resets
                                 ;; XDG_DATA_DIRS after flatpak's profile.d
                                 ;; script, so launchers did not list them.
                                 ":" (or (getenv "HOME") "")
                                 "/.local/share/flatpak/exports/share"
                                 ":/var/lib/flatpak/exports/share")))
        (unless (getenv "XDG_RUNTIME_DIR")
          (setenv "XDG_RUNTIME_DIR"
                  (string-append "/run/user/" (number->string (getuid)))))
        ;; ~/Pictures, ~/Music, ... and ~/.config/user-dirs.dirs, where
        ;; missing: Snapshot could not save ("Could not find
        ;; XDG_PICTURES_DIR").  Desktop sessions run this at login.
        (system* #$(file-append xdg-user-dirs "/bin/xdg-user-dirs-update"))
        ;; Keep the session's output (greetd discards it): /tmp/sway-UID.log,
        ;; the previous session's in sway-UID.log.old (a session that died
        ;; was lost at the next login, 2026-12-15).
        (let* ((name (string-append "/tmp/sway-" (number->string (getuid))
                                    ".log"))
               (log (begin
                      (false-if-exception
                       (rename-file name (string-append name ".old")))
                      (open-file name "w"))))
          (dup2 (fileno log) 1)
          (dup2 (fileno log) 2))
        ;; A session bus for mako and other clients, as for Phosh.  The
        ;; config is ~/.config/sway/config (skeleton below).
        (execl #$(file-append dbus "/bin/dbus-run-session")
               "dbus-run-session" "--"
               ;; PipeWire, WirePlumber, pipewire-pulse for the session.
               #$pro1x-audio-session
               #$(file-append sway "/bin/sway")))))

;; Both built against json-c/pro1x: json-c 0.19 leaked every parsed
;; object (swaybar grew about 0.5 GB an hour).
(define sway-session (make-sway-session "start-sway" swayfx/pro1x "swayfx"))

(define* (pro1x-mobile-operating-system #:key (root-ssh-keys '()))
  "Return the Pro¹x mobile operating system; ROOT-SSH-KEYS are public key
files root may log in with.  It boots the encrypted layout of
scripts/flash.sh, and a plain one flashed before: it finds out which from
the disk (services/fde.scm)."
(operating-system
  (host-name "pro1x")
  (timezone "UTC")
  (locale "en_US.utf8")

  ;; ── Kernel ────────────────────────────────────────────────────────────────
  (kernel linux-pro1x)
  ;; Shared with the recovery system (system common).
  (kernel-arguments
   (append %pro1x-kernel-arguments %default-kernel-arguments))
  (initrd-modules %pro1x-initrd-modules)
  (initrd %pro1x-initrd)

  ;; ── Firmware ──────────────────────────────────────────────────────────────
  ;; firmware-fxtec-qx1050-mafp: the fingerprint trusted app (proprietary).
  ;; wireless-regdb: the Wi-Fi rules of each country (regulatory.db).
  (firmware (list linux-firmware firmware-fxtec-qx1050
                  firmware-fxtec-qx1050-mafp wireless-regdb))

  ;; ── Bootloader ────────────────────────────────────────────────────────────
  (bootloader
   (bootloader-configuration
    (bootloader pro1x-extlinux-bootloader)
    (targets '("/dev/disk/by-partlabel/userdata"))
    ;; "GNU Guix Boot Options" stays 10 s (it cannot be navigated with the
    ;; phone buttons; hold volume-down at power-on for the U-Boot menu).
    (timeout 10)))

  ;; ── Filesystems ───────────────────────────────────────────────────────────
  (file-systems
   (cons (pro1x-root-file-system)
         %base-file-systems))

  ;; ── Home skeleton for new accounts ────────────────────────────────────
  ;; Sway, foot and mpv: small files that include the port's, which follow
  ;; deploys (copies would go stale).  The bar has none: pro1x-bar uses
  ;; the port's block lists unless ~/.config/i3status-rust/ has its own.
  (skeletons
   (append
    `((".config/sway/config"
       ,(file-append pro1x-sway-config "/share/pro1x-sway/config"))
      (".config/foot/foot.ini"
       ,(file-append pro1x-sway-config "/share/pro1x-sway/foot-user.ini"))
      (".config/mpv/mpv.conf"
       ,(file-append pro1x-sway-config "/share/pro1x-sway/mpv-user.conf"))
      ;; XDG user directories, set when the account is created (first boot
      ;; after flashing), as xdg-user-dirs-update would write them: Snapshot
      ;; saves into XDG_PICTURES_DIR and failed without it (2026-10-30).
      (".config/user-dirs.dirs"
       ,(plain-file "user-dirs.dirs"
                    (string-append
                     "XDG_DESKTOP_DIR=\"$HOME/Desktop\"\n"
                     "XDG_DOCUMENTS_DIR=\"$HOME/Documents\"\n"
                     "XDG_DOWNLOAD_DIR=\"$HOME/Downloads\"\n"
                     "XDG_MUSIC_DIR=\"$HOME/Music\"\n"
                     "XDG_PICTURES_DIR=\"$HOME/Pictures\"\n"
                     "XDG_PUBLICSHARE_DIR=\"$HOME/Public\"\n"
                     "XDG_TEMPLATES_DIR=\"$HOME/Templates\"\n"
                     "XDG_VIDEOS_DIR=\"$HOME/Videos\"\n"))))
    (pro1x-root-key-skeletons root-ssh-keys)
    (default-skeletons)))

  ;; ── User accounts ─────────────────────────────────────────────────────────
  (users
   (cons*
    (user-account
     (name "user")
     (group "users")
     (home-directory "/home/user")
     (supplementary-groups
      '("wheel" "netdev" "video" "input" "audio" "feedbackd" "seat"))
     ;; Change this before relying on it.
     (password (crypt "123456" "$6$abc")))
    %base-user-accounts))

  ;; feedbackd group is added by pro1x-hardware-service-type via account-service-type

  ;; Guix's default sudoers, plus tuigreet's power menu (F12): the greeter
  ;; runs as "greeter", and halt/reboot need root (Shepherd's socket).
  (sudoers-file
   (plain-file "sudoers"
               (string-append (plain-file-content %sudoers-specification)
                              "greeter ALL=(root) NOPASSWD: "
                              "/run/current-system/profile/sbin/halt, "
                              "/run/current-system/profile/sbin/reboot\n"
                              ;; The Sway power menu (pro1x-power-menu).
                              "%wheel ALL=(root) NOPASSWD: "
                              "/run/current-system/profile/sbin/halt, "
                              "/run/current-system/profile/sbin/reboot, "
                              "/run/current-system/profile/bin/pro1x-sleep, "
                              ;; Quick actions' Tests: the suspend stress test.
                              "/run/current-system/profile/bin/pro1x-suspend-stress, "
                              ;; Quick actions' hotspot: expel, ban.
                              "/run/current-system/profile/bin/pro1x-hotspot-admin, "
                              ;; Wi-Fi power saving: quick actions, streams.
                              "/run/current-system/profile/bin/pro1x-wifi-powersave, "
                              ;; The stream's HTTPS name on the hotspot:
                              ;; the browser streams', and wl-cast's, which
                              ;; `wl-cast start' runs itself.
                              "/run/current-system/profile/bin/pro1x-stream-cert, "
                              "/run/current-system/profile/bin/wl-cast-cert, "
                              ;; Waydroid's wake triggers: a device on the
                              ;; kernel's LE auto-connect list.
                              "/run/current-system/profile/bin/pro1x-bt-autoconnect, "
                              ;; Quick actions' x86 emulator (FEX service).
                              "/run/current-system/profile/bin/x86-emulator, "
                              ;; Quick actions' Waydroid: its image.
                              "/run/current-system/profile/bin/pro1x-waydroid-admin, "
                              ;; The stream menu's TESTS: Bluetooth logs.
                              "/run/current-system/profile/bin/pro1x-bt-log, "
                              ;; And its limits.
                              "/run/current-system/profile/bin/pro1x-waydroid-limits, "
                              ;; Quick actions' timezone.
                              "/run/current-system/profile/bin/pro1x-timezone-admin, "
                              ;; Its CPU mode line.
                              "/run/current-system/profile/bin/pro1x-cpu-mode, "
                              ;; Quick actions' charge limit.
                              "/run/current-system/profile/bin/pro1x-charge-limit, "
                              ;; Quick actions' Power use: the system bus's traffic.
                              "/run/current-system/profile/bin/pro1x-power-admin\n")))

  ;; ── Services ──────────────────────────────────────────────────────────────
  (services
   (append
    (list
     ;; ── Hardware
     (service pro1x-hardware-service-type)
     ;; Backlight writable by the video group (brightnessctl's rules).
     (udev-rules-service 'brightnessctl brightnessctl)

     (service pro1x-usb-network-service-type)
     ;; The screen as a USB webcam for a computer on the cable
     ;; (device/usb-video): `herd start pro1x-usb-video' switches the USB
     ;; gadget to one with a UVC camera beside the network, then
     ;; pro1x-usb-video start in the session.  Needs a kernel with
     ;; CONFIG_USB_CONFIGFS_F_UVC; not yet tested (2026-11-27).
     ;; (service pro1x-usb-video-service-type)
     ;; x86 and x86-64 Linux programs run through FEX as if native
     ;; (binfmt_misc).  Each user runs FEXRootFSFetcher once for the x86
     ;; libraries.
     ;; (service pro1x-fex-binfmt-service-type)
     ;; x86 Windows programs run in Hangover, an ARM64 Wine with its own
     ;; emulator for x86 code: FEX, or Box64 (often faster for 32-bit
     ;; games).  Independent of the FEX service above; a Linux launcher
     ;; that starts Windows games needs both.
     ;; (service pro1x-hangover-service-type
     ;;          (pro1x-hangover-configuration (backend 'box64)))
     (service pro1x-keyboard-service-type
              (pro1x-keyboard-configuration
               (xkb-layout "us")
               (xkb-variant "intl")))
     (service pro1x-modem-service-type)
     (service pro1x-audio-service-type)
     (service pro1x-camera-service-type)
     (service pro1x-sensors-service-type)
     ;; Fingerprints: the TA's supplicant and loader, pro1x-fpd; at boot,
     ;; on the generation's own kernel only.
     (service pro1x-fingerprint-service-type)
     ;; Waydroid: the Android image is downloaded from quick actions, or by
     ;; `sudo waydroid init' (add `-s GAPPS' for Google's apps); D-Bus starts
     ;; the container.
     (service waydroid-service-type)
     ;; Wi-Fi positioning for Android while it has no GPS fix, when quick
     ;; actions' "Wi-Fi positioning" is on (off by default).
     (service pro1x-geoclue-service-type)
     (service pro1x-rootfs-resize-service-type)
     ;; Snapshots of /home with btrbk, on a btrfs root.
     (service pro1x-snapshots-service-type)
     (service pro1x-boot-success-service-type)
     (service pro1x-boot-menu-service-type
              (pro1x-boot-menu-configuration
               (generations 4)))

     ;; seatd: minimal seat manager; libseat uses its socket to open a DRM
     ;; session without needing a PAM login.  Provides the 'elogind symbol so
     ;; services that require elogind also wait for seatd.
     (service seatd-service-type)

     ;; UPower: Phosh's battery indicator and GNOME Settings read the battery
     ;; through it; without it Phosh showed a wrong battery state (sway's
     ;; i3status-rust reads sysfs and was right).
     (service upower-service-type)

     ;; ── Session desktop files ─────────────────────────────────────────────
     ;; Session entries in /etc/wayland-sessions for tuigreet, with absolute
     ;; store paths in Exec= so they work regardless of login-shell PATH.
     ;; tuigreet sorts them by Name; the numbers give the order Sway, Phosh,
     ;; Sxmo (the author's choice, Sway first).
     (simple-service 'wayland-sessions etc-service-type
       (list
        `("wayland-sessions/phosh.desktop"
          ,(mixed-text-file "phosh.desktop"
             "[Desktop Entry]\nName=2 Phosh\nExec="
             phosh-pro1x-session
             "\nType=Application\n"))
        `("wayland-sessions/swmo.desktop"
          ,(mixed-text-file "swmo.desktop"
             "[Desktop Entry]\nName=3 Sxmo + Sway\nExec="
             sxmo-session
             "\nType=Application\n"))
        `("wayland-sessions/sway.desktop"
          ,(mixed-text-file "sway.desktop"
             "[Desktop Entry]\nName=1 Sway\nExec="
             sway-session
             "\nType=Application\n"))))

     ;; Readline (bash and others): no bell.  Tab with several completions
     ;; rang the terminal bell, which lights the LED and vibrates (foot's
     ;; [bell], feedbackd's bell-terminal); real bells from programs still
     ;; do (author, 2026-10-31).
     (simple-service 'pro1x-inputrc etc-service-type
       (list `("inputrc" ,(plain-file "inputrc" "set bell-style none\n"))))

     ;; tmux: mouse mode, so that touches (foot passes them on as pointer
     ;; events) pick panes and windows, drag borders and scroll.  Read
     ;; before ~/.tmux.conf, which can turn it off.
     (simple-service 'pro1x-tmux-conf etc-service-type
       (list `("tmux.conf" ,(plain-file "tmux.conf" "set -g mouse on\n"))))

     ;; Device settings shared by the Sway and Sxmo sessions; the port's
     ;; Sway desktop (keys, menus, bar, rules) in its own directory, which
     ;; ~/.config/sway/config includes and Sxmo does not.  Both follow
     ;; deploys.
     (simple-service 'sway-device-config etc-service-type
       (list
        `("sway/config.d/pro1x.conf"
          ,(file-append pro1x-sway-config "/share/pro1x-sway/pro1x.conf"))
        `("sway/pro1x.d/desktop.conf"
          ,(file-append pro1x-sway-config "/share/pro1x-sway/desktop.conf"))
        `("sway/pro1x.d/blank.conf"
          ,(file-append pro1x-sway-config "/share/pro1x-sway/blank.conf"))
        `("sway/pro1x.d/super.conf"
          ,(file-append pro1x-sway-config "/share/pro1x-sway/super.conf"))
        `("sway/pro1x-effects/swayfx.conf"
          ,(file-append pro1x-sway-config "/share/pro1x-sway/effects-swayfx.conf"))))

     ;; The screen-cast portal's back end: no question asked (the
     ;; interactive stream opens it unattended): the panel, or the stream's
     ;; own output while it has one (pro1x-stream-output); at most 30 frames
     ;; a second, linear buffers, which the GPU imports.  A file of the same
     ;; name in ~/.config/xdg-desktop-portal-wlr/ takes precedence.
     (simple-service 'xdg-desktop-portal-wlr-config etc-service-type
       (list
        `("xdg/xdg-desktop-portal-wlr/config"
          ,(plain-file "xdg-desktop-portal-wlr-config"
                       "[screencast]\nmax_fps=30\nchooser_type=simple\n\
chooser_cmd=/run/current-system/profile/bin/pro1x-stream-output\n\
force_mod_linear=1\n"))))

     ;; /etc/phoc.ini — scale 1.75 for the 1080×2160 panel (author's
     ;; default, 2026-10-30; was 2).  Phosh does not save display changes,
     ;; so a scale set in Settings lasts until logout; to keep one, copy
     ;; this file to ~/.config/phoc/phoc.ini and edit it there.
     (simple-service 'phosh-config etc-service-type
       (list
        `("phoc.ini"
          ,(plain-file "phoc.ini"
                       "[core]\n[output:DSI-1]\nscale=1.75\n"))))

     ;; /etc/pam.d/phosh: the lock screen checks the passcode with PAM
     ;; service "phosh"; without it PAM falls back to "other" and denies.
     (simple-service 'phosh-pam pam-root-service-type
       (list (unix-pam-service "phosh")))

     ;; Real-time scheduling for the audio group.  PipeWire's module-rt asks
     ;; for priority 88 and got none (limit 0), so under load its audio
     ;; thread waited and players missed their deadlines: heard as crackling,
     ;; on the speaker and in the interactive stream (2026-11-18: mpv 5614
     ;; errors in pw-top during one stream).  pam_limits sets these at login.
     (service pam-limits-service-type
       (list (pam-limits-entry "@audio" 'both 'rtprio 95)
             (pam-limits-entry "@audio" 'both 'nice -19)
             (pam-limits-entry "@audio" 'both 'memlock 'unlimited)))

     ;; Console font for tuigreet: Terminus 28 bold doubled (setfont -d),
     ;; 28x56, about 77x19 cells in landscape (author: bigger; it was
     ;; sun12x22 doubled, 24x44, and 16x32 before that).  Guix's
     ;; console-font-service-type needs mingetty's term-ttyN, removed here.
     ;; Each activation remakes /etc/localtime from the timezone field: the
     ;; zone chosen in the quick actions is put back after it.
     (simple-service 'pro1x-timezone activation-service-type
       #~(system* #$(file-append pro1x-sway-config
                                 "/bin/pro1x-timezone-admin")
                  "apply"))
     ;; Finds the zone at each new connection, if Automatic is on.
     (simple-service 'pro1x-timezone-watch shepherd-root-service-type
       (list (shepherd-service
              (provision '(pro1x-timezone-watch))
              (requirement '(networking))
              (documentation "Update the timezone when the network changes.")
              (start #~(make-forkexec-constructor
                        (list #$(file-append pro1x-sway-config
                                             "/bin/pro1x-timezone-admin")
                              "watch")))
              (stop #~(make-kill-destructor)))))
     (simple-service 'pro1x-console-font shepherd-root-service-type
       (list (shepherd-service
              (provision '(pro1x-console-font))
              (requirement '(virtual-terminal))
              (one-shot? #t)
              (documentation "Console on tty1: 28x56 font, Dracula palette,
kernel messages up to info (kept by pstore).")
              (start #~(lambda _
                         (system* #$(file-append kbd "/bin/setfont")
                                  "-C" "/dev/tty1" "-d"
                                  #$(file-append
                                     font-terminus "/share/consolefonts/"
                                     "ter-v28b.psf.gz"))
                         ;; Dracula (draculatheme.com) as the 16 console
                         ;; colours, red/green/blue rows; colour 0 is the
                         ;; background #282a36.  Not vt.default_* on the
                         ;; kernel command line: U-Boot refuses command
                         ;; lines over 511 bytes (CONFIG_SYS_CBSIZE=512).
                         (system* #$(file-append kbd "/bin/setvtrgb")
                                  #$(plain-file "dracula.vtrgb" "\
40,255,80,241,189,255,139,248,98,255,105,255,214,255,164,255
42,85,250,250,147,121,233,248,114,110,255,255,172,146,255,255
54,85,123,140,249,198,253,242,164,110,148,165,255,223,255,255
"))
                         ;; No kernel messages on the consoles: tuigreet is a
                         ;; text console, and late driver messages drew over
                         ;; it.  pro1x-sleep raises the level around each
                         ;; suspend, so that the pstore console keeps a
                         ;; resume crash; they stay in dmesg otherwise.
                         (system* #$(file-append util-linux "/bin/dmesg")
                                  "-n" "1")
                         #t)))))

     ;; ── greetd + tuigreet session picker ─────────────────────────────────
     ;; Replaces the direct phosh shepherd service.  tuigreet shows a session
     ;; menu on VT1; sessions are in /etc/wayland-sessions (above).
     ;; --session-wrapper "bash -lc" sources the login profile so PATH and
     ;; XDG_DATA_DIRS are populated before the session script runs.
     (service greetd-service-type
              (greetd-configuration
               ;; The Sway greeter (pro1x-greeter): seatd's socket for the
               ;; display and input, input for the slider's state.
               (greeter-supplementary-groups '("seat" "input" "video"))
               (terminals
                (list
                 (greetd-terminal-configuration
                  (terminal-vt "1")
                  (terminal-switch #t)
                  (extra-shepherd-requirement
                   '(udev dbus-system seatd pro1x-console-font))
                  (default-session-command pro1x-greeter))))))

     ;; gtklock: Sway's lock screen (pro1x-lock), with an on-screen keyboard
     ;; when the hardware keyboard is closed.  Its PAM service, like
     ;; swaylock's below.
     (service screen-locker-service-type
              (screen-locker-configuration
               (name "gtklock")
               (program (file-append gtklock-4 "/bin/gtklock"))
               (using-pam? #t)
               (using-setuid? #f)))

     ;; swaylock's PAM service: without it swaylock cannot unlock, so Sway
     ;; had no idle lock (pro1x-idle --sway locks after lock-after).  Kept
     ;; as pro1x-lock's fallback.
     (service screen-locker-service-type
              (screen-locker-configuration
               (name "swaylock")
               ;; swaylock-effects: swaylock with a clock in its ring
               ;; (pro1x-lock); same command and PAM service.
               (program (file-append swaylock-effects "/bin/swaylock"))
               (using-pam? #t)
               (using-setuid? #f)))

     ;; tuigreet's --remember and --remember-user-session write the last
     ;; user and each user's last session in /var/cache/tuigreet, which did
     ;; not exist (no /var/cache at all), so nothing was remembered.
     (simple-service 'tuigreet-cache activation-service-type
       (with-imported-modules '((guix build utils))
         #~(begin
             (use-modules (guix build utils))
             (let ((dir "/var/cache/tuigreet")
                   (greeter (false-if-exception (getpwnam "greeter"))))
               (mkdir-p dir)
               (when greeter
                 (chown dir (passwd:uid greeter) (passwd:gid greeter)))))))

     ;; D-Bus (required by Phosh, ModemManager, iio-sensor-proxy etc.)
     (service dbus-root-service-type)
     ;; AccountsService, started by D-Bus: GNOME Settings' Users page (the
     ;; user's name and picture, and its Fingerprint Login row) needs it.
     (service accountsservice-service-type)
     ;; GTK 3 finds its input-method modules (the Wayland one talks to the
     ;; on-screen keyboard) only through this variable: GTK has no cache of
     ;; its own here and gtk+ is not in the profile itself, so its search
     ;; path is never set.  Without it no GTK 3 text field asked for stevia
     ;; in Phosh (2026-10-30).
     (simple-service 'gtk3-im-modules session-environment-service-type
                     '(("GUIX_GTK3_IM_MODULE_FILE"
                        . "/run/current-system/profile/lib/gtk-3.0/3.0.0/immodules-gtk3.cache")))
     ;; BlueZ.  The WCN3950 works when powered from boot; on Linux 7.1 it
     ;; does not answer again after a power-down (reported on SailfishOS,
     ;; gone on 7.3), so it is powered at start and toggling it off in the
     ;; shell can need a reboot to bring it back.
     ;; Background connections (Waydroid's Bluetooth bridge, the Tesla
     ;; phone key: the kernel's LE auto-connect list) scan 30 ms every
     ;; 1.28 s, as Android does, instead of 30 ms every 60 ms: values from
     ;; waydroid-host-stack (docs/tesla-passive-autoconnect.md).
     ;; The phone key gives up about 3.3 s after it asks for the car, and
     ;; Waydroid hears of the link only once BlueZ has read the car's
     ;; services: 3.4 s on 2026-11-27, the car forgotten 30 s after it was
     ;; last seen (a new scan, its cached services gone) and 16 round trips
     ;; at the 45 ms interval.  So devices seen stay known (their services
     ;; cached: GATT Cache is "always"; until bluetoothd restarts, in memory
     ;; only), and LE links run at 11.25 to 15 ms, Android's high priority.
     (service bluetooth-service-type
              (bluetooth-configuration
               (auto-enable? #t)
               (temporary-timeout 0)
               (min-connection-interval 9)
               (max-connection-interval 12)
               (scan-interval-auto-connect #x0800)
               (scan-window-auto-connect #x0030)))
     ;; Keeping every device heard made 1636 in BlueZ (2026-12-04), and
     ;; bluetoothctl took 30 s per call: those only heard are forgotten,
     ;; hourly once there are more than 200 (pro1x-bt-cleanup).
     (simple-service 'pro1x-bt-cleanup shepherd-root-service-type
       (list (shepherd-service
              (provision '(pro1x-bt-cleanup))
              (requirement '(bluetooth))
              (documentation "Forget the Bluetooth devices BlueZ only heard.")
              (modules '((shepherd service timer)))
              (start #~(make-timer-constructor
                        (cron-string->calendar-event "17 * * * *")
                        (command
                         (list #$(file-append pro1x-sway-config
                                              "/bin/pro1x-bt-cleanup")))
                        #:log-file "/var/log/pro1x-bt-cleanup.log"))
              (stop #~(make-timer-destructor))
              (actions (list shepherd-trigger-action)))))

     ;; mDNS: GNOME Network Displays finds Chromecasts and Miracast
     ;; receivers on the network through it ("Failed to create avahi
     ;; client: Daemon not running", 2026-11-22), as Moonlight finds
     ;; Sunshine.  Wi-Fi Direct Miracast goes through NetworkManager.
     (service avahi-service-type)

     ;; NetworkManager + wpa_supplicant (NM requires wireless-daemon)
     (service network-manager-service-type
              (network-manager-configuration
               ;; In conf.d, not through etc-service-type: an /etc entry
               ;; makes /etc/NetworkManager a read-only store link, and NM's
               ;; activation then fails to create system-connections.
               (extra-configuration-files
                (list
                 ;; Leave usb0 to pro1x-usb-network (static IP, dnsmasq).
                 `("unmanaged.conf"
                   ,(plain-file "nm-unmanaged.conf"
                                "[keyfile]\nunmanaged-devices=interface-name:usb0\n"))
                 ;; Saved connections stay where earlier images put them.
                 `("connections.conf"
                   ,(plain-file "nm-connections.conf"
                                "[keyfile]\npath=/var/lib/NetworkManager/system-connections\n"))
                 ;; Wi-Fi power saving on by default for new networks.
                 ;; Streams and the hotspot beside a network turn it off
                 ;; while they run (pro1x-wifi-powersave hold): the WCN3990
                 ;; firmware does not support a client in power save next
                 ;; to ap0.  Harmless on ap0 itself (an access point has no
                 ;; power save to set).
                 `("wifi-powersave.conf"
                   ,(plain-file "nm-wifi-powersave.conf"
                                "[connection]\nwifi.powersave=3\n"))))))
     (service wpa-supplicant-service-type)

     ;; NTP — no hardware RTC; -g allows stepping the clock from 1970
     (service ntp-service-type
              (ntp-configuration
               (allow-large-adjustment? #t)))

     ;; SSH
     (service openssh-service-type
              (openssh-configuration
               (password-authentication? #t)
               ;; Root by key only, for guix deploy (scripts/deploy.sh).
               (permit-root-login 'prohibit-password)
               (authorized-keys (pro1x-root-authorized-keys root-ssh-keys))))

     pro1x-reload-bus-service
     ;; The previous boot's kernel log and crash dumps, to /var/log/pstore.
     pro1x-pstore-service
     ;; /etc/guix/config.scm: the owner's starting configuration.
     (pro1x-user-config-service '(fxtec-pro1x system mobile)
                                'pro1x-mobile-operating-system))

    ;; Base services — delete mingetty/login/console-font (greetd owns VT1;
    ;; console-font depends on term-ttyN provided by mingetty so must go too).
    (modify-services %base-services
      (delete login-service-type)
      (delete mingetty-service-type)
      (delete console-font-service-type))))

  ;; ── System packages ───────────────────────────────────────────────────────
  (packages
   (append
    (list
     ;; Mobile UIs
     phoc-pro1x
     phosh-pro1x
     ;; Phosh Mobile Settings opens from the gear in Phosh's top panel,
     ;; GNOME Settings from a long press on a quick setting.
     phosh-mobile-settings
     gnome-control-center
     ;; nm-connection-editor: every Wi-Fi setting (WPA2 Enterprise), which
     ;; nmtui lacks and GNOME Settings closes on (author, 2026-11-05).
     network-manager-applet
     sxmo-utils
     clickclack
     ;; Sway session (config: device/sway, Super = yellow arrows)
     foot swayfx/pro1x wdisplays swayidle swaylock-effects mako
     ;; On-screen bar for volume and brightness (pro1x-osd).
     wob
     gtklock-4 gtklock-virtkb-module
     sway-launcher-desktop pro1x-sway-config fzf/sync-screens jq
     ;; On-screen keyboard in Sway (Phosh starts it by store path).
     stevia
     ;; Event sounds for feedbackd (ringtone, messages): only alsa and gnome
     ;; sounds were installed, no theme with the freedesktop names.
     sound-theme-freedesktop
     ;; The default "pro1x" theme: calmer ringtone and message sounds.
     pro1x-sounds
     ;; Sway and Phosh backgrounds (light and dark).
     pro1x-wallpapers
     ;; Bluetooth manager for Sway's quick actions (Right on Bluetooth).
     bluetuith
     ;; GPU monitor (author): Sway's quick actions open it on the GPU line.
     nvtop
     i3status-rust font-awesome
     ;; foot's font (skeleton foot.ini).
     font-iosevka-term
     ;; Chinese, Japanese and Korean, which no other font here has.
     font-google-noto-sans-cjk
     grim slurp wl-clipboard brightnessctl playerctl
     ;; xdg-open and friends, for scripts and apps that open files and
     ;; links (author).
     xdg-utils
     ;; Screen recording (author).
     wf-recorder
     ;; The quick actions' Stream line.
     catt gnome-network-displays pro1x-stream-webrtc
     ;; wl-cast, tried in quick actions' streams beside pro1x-stream's
     ;; browser streams (its buttons and hook: pro1x-sway-config).
     wl-cast
     ;; File manager (author): Nautilus, adaptive (libadwaita), fits the
     ;; phone in portrait.
     nautilus
     ;; Browser, terminal, editors
     ;; Epiphany (GNOME Web): adaptive, fits the phone in Phosh; IceCat kept.
     icecat epiphany gnome-console
     ;; LibreWolf: Firefox 158 with privacy defaults; aarch64 substitutes on
     ;; bordeaux (nonguix's firefox is x86_64 only).
     librewolf
     ;; emacs-pgtk: native Wayland.  The plain emacs is an X11 build and
     ;; fell back to the terminal in Sway, which runs without XWayland.
     emacs-pgtk mpv nnn
     ;; mpv plays links with yt-dlp (Super+y: the clipboard's URL); bpytop,
     ;; the system monitor in quick actions' CPU mode (author, 2026-11-06).
     yt-dlp bpytop
     ;; sensors, opened by a click on the bar's temperature (author).
     lm-sensors
     ;; Key remapping per app, as on the author's PC (desktop.conf).
     xremap-wlroots
     calls chatty
     ;; The camera: stills at 12 MP, tap to focus, ISO, flash (ours, on
     ;; libcamera with moWerk's patches); Snapshot stays.
     pro1x-camera-app
     ;; Image viewer (Loupe: adaptive), the camera's last photo opens in it.
     loupe
     ;; Sway's autotiling: splits along the focused window's longer side.
     i3-autotiling
     ;; Sway Overview: workspaces as window outlines (window switcher).
     sov-pro1x
     ;; Alarms, timers, world clocks (author).  It rings only while the
     ;; phone is awake: waking from suspend or power-off for an alarm is
     ;; not done yet.
     gnome-clocks
     ;; GPS (author): Satellite shows satellites, fix and speed from the
     ;; modem's NMEA through ModemManager, and records GPX tracks.
     satellite
     ;; callaudiod: Calls switches speaker and earpiece and mutes the
     ;; microphone through it (org.mobian_project.CallAudio).  It was only a
     ;; library dependency of Calls, so its D-Bus service was not found and
     ;; the speaker and mute buttons did nothing (author, 2026-10-30).
     libcallaudio/pro1x
     ;; Fetch MMS launcher (the session starts the reminder).
     pro1x-mms-fetch
     ;; Camera viewer: libcamera's cameras reach it through PipeWire
     ;; (WirePlumber's libcamera monitor); cameractrl only sets controls.
     ;; It saves photos with jifmux (gst-plugins-bad) into XDG_PICTURES_DIR
     ;; (~/.config/user-dirs.dirs, skeleton below): without either, "Could
     ;; not take picture" (2026-10-30).
     snapshot gst-plugins-bad xdg-user-dirs
     ;; GStreamer's V4L2 decoders (v4l2h264dec, v4l2h265dec, v4l2vp9dec on
     ;; Venus), which players and WebKit pick before software ones, and
     ;; its common demuxers (mp4, matroska); it was not installed at all.
     gst-plugins-good
     ;; Video player for films: GStreamer hands Venus's frames to GTK,
     ;; which gives them to Sway as they are; mpv copies and redraws each
     ;; one on the GPU.  1080p30: about 2 % CPU against 65 % for mpv, and
     ;; GPU room left for a screen cast (2026-11-22).
     showtime
     ;; Portals: libadwaita apps read dark/light from the Settings portal
     ;; (gtk backend per Phosh's portals.conf); without them GNOME
     ;; Settings' dark mode changed nothing (2026-10-30).
     xdg-desktop-portal xdg-desktop-portal-gtk xdg-desktop-portal-wlr/pro1x
     ;; feedbackd: vibration and event feedback for Phosh, Calls, Chatty.
     ;; It was only a dependency, not in the profile, so its D-Bus session
     ;; service was not found and nothing vibrated.  fbcli to test.
     ;; feedbackd-0.8: the version Phosh and Calls are built with here.
     feedbackd-0.8
     ;; A vibration pattern by hand, without feedbackd (tools/haptics-demo.sh).
     pro1x-vibrate
     ;; bluetoothctl, btmgmt: the BlueZ tools were missing, so Bluetooth
     ;; could not be tested from a shell (the daemon came from the service).
     bluez
     libqmi libqrtr-glib
     iw ntp usbutils vim git font-terminus
     ;; rsync: copies to and from the phone (scp comes with openssh).
     rsync
     ;; iperf3: the hotspot's speed tests (scripts/hotspot-ab-test.sh).
     iperf
     gsettings-desktop-schemas pro1x-gsettings-defaults
     ;; Phosh requires these schemas at runtime: gnome-settings-daemon for
     ;; org.gnome.settings-daemon.plugins.power (phosh-pro1x compiles them in).
     gnome-settings-daemon)
    %base-packages))))
