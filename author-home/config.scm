;;; ~/.config/guix/config.scm — this phone's system, built by
;;; scripts/deploy.sh from the PC or `sudo guix system reconfigure' here.
;;; Merged with the port's template on 2026-11-06, refreshed on 2026-11-17: every option is listed,
;;; commented, with its default; the ones set here are the author's.

(use-modules (gnu)
             (btv tailscale)                    ; tailscale channel
             (fxtec-pro1x services hardware)
             (fxtec-pro1x services keyboard)
             (fxtec-pro1x services waydroid)
             (fxtec-pro1x services usb-video)
             (fxtec-pro1x services fex)
             (fxtec-pro1x services hangover)
             (fxtec-pro1x system mobile))
(use-package-modules package-management shells)   ; flatpak, fish

(define base
  (pro1x-mobile-operating-system))


(operating-system
  (inherit base)
  (packages (cons* tailscale flatpak fish (operating-system-packages base)))
  ;; fish as the login shell (console, SSH); the sessions still start
  ;; through bash -l, which reads ~/.profile.
  (users (map (lambda (user)
                (if (string=? (user-account-name user) "user")
                    (user-account
                     (inherit user)
                     (shell (file-append fish "/bin/fish")))
                    user))
              (operating-system-users base)))
  (services
   (cons* (service tailscale-service-type)
          ;; The screen as a USB webcam for a computer on the cable:
          ;; `sudo herd start pro1x-usb-video' switches the USB gadget to one
          ;; with a camera beside the network, then `pro1x-usb-video start'
          ;; in the session; `herd stop' brings the usual gadget back.
          (service pro1x-usb-video-service-type)
          ;; x86 and x86-64 Linux programs run through FEX as if native
          ;; (binfmt_misc).  Each user runs FEXRootFSFetcher once for the
          ;; x86 libraries.
          (service pro1x-fex-binfmt-service-type)
          ;; x86 Windows programs in Hangover, an ARM64 Wine with its own
          ;; emulator for the x86 code: Box64 (faster here) or FEX.
          (service pro1x-hangover-service-type
                   (pro1x-hangover-configuration (backend 'box64)))
          (simple-service 'flatpak-profile etc-service-type
            `(("profile.d/flatpak.sh"
               ,(file-append flatpak "/etc/profile.d/flatpak.sh"))))
          (modify-services (operating-system-user-services base)
            ;; Android at login; "Sleep when unused" (quick actions) freezes it
            ;; while none of its apps is shown.
            (waydroid-service-type
             config => (waydroid-configuration
                        (inherit config)
                        (autostart? #t)
                        ;; Multisampled render-to-texture (cheap MSAA) hidden
                        ;; from Android: on the Adreno 610's small tile memory
                        ;; it made 3D scenes like the Tesla app's car take
                        ;; seconds a frame.  Apps then draw without MSAA, with
                        ;; slightly jagged edges.  #t shows it again, for an
                        ;; app that needs MSAA or draws wrongly without it.
                        (gpu-multisample? #f)
                        (gpu-tiling? #t)
                        ;; Limits on Android, as set in quick actions.
                        (memory-limit "4G")
                        (cpu-cores 6)
                        (cpu-priority (quote low))))
            ;; ' then c types ç instead of ć.
            (pro1x-keyboard-service-type
             config => (pro1x-keyboard-configuration
                        (inherit config)
                        (cedilla? #t)))
            (pro1x-hardware-service-type
             config => (pro1x-hardware-configuration
                        (inherit config)
                        ;; Set here (the rest are defaults, below).
                        (keyboard-languages (quote ("fr")))
                        (keyboard-layouts (quote ("us" "fr")))
                        (notification-leds
                         '(("message-missed-sms" "blue")
                           ("message-missed-instant" "blue")
                           ("phone-missed-call" "#8000FF")
                           ("bell-terminal" "white")))
                        ;; The port's template, for reference:
  ;;                Every option, with its default; uncomment to change.
  ;;                Screen: seconds without input (#f: never), dim level in % of maximum.
  ;;                (dim-after 150)
  ;;                (dim-level 20)
  ;;                (blank-after 180)
  ;;                Lock this many seconds after blanking (0: at once; #f: never).
  ;;                (lock-after 120)
  ;;                Suspend after this many minutes locked (#f: never; Sway).
  ;;                (auto-sleep #f)
  ;;                A swap file of this size in /swap, for idle memory
  ;;                (#f: none; one already made stays until removed by hand).
  ;;                (swap-size "8G")
  ;;                Double tap on the touchscreen wakes the panel.
  ;;                (double-tap-wake? #t)
  ;;                Light or dark themes are set in Phosh, which writes into dconf; Sway reuses it.
  ;;                Rows to black out at the panel's top and bottom.
  ;;                (display-top-gap 0)
  ;;                (display-bottom-gap 0)
  ;;                On-screen keyboard: word completion dictionaries besides English, any of
  ;;                "fr" "de" "it" (no Spanish in Guix); quick actions combines them, or off.
  ;;                (keyboard-languages '())
  ;;                Its layouts (xkb names), independent of the dictionaries; quick actions
  ;;                chooses among them.
  ;;                (keyboard-layouts '("us"))
  ;;                A short vibration on each key.
  ;;                (keyboard-haptics? #t)
  ;;                Vibration strength, 1-127 (stock 59): every vibration; higher warms
  ;;                the motor more.
  ;;                (vibration-level 105)
  ;;                At each Sway login: Firefox-family browsers fitted to portrait, with a
  ;;                mobile user agent there; #f stops it, what it added stays.
  ;;                (browser-fit? #t)
  ;;                The lock screen's on-screen keyboard: 'dark or 'light.
  ;;                (lock-keyboard 'dark)
  ;;                Charging: stop at this % (#f: charge to full), again at or below the second;
  ;;                quick actions overrides until reboot.  Stay awake while charging (7.3 kernel).
  ;;                (charge-limit 85)
  ;;                (charge-resume 80)
  ;;                (charging-awake? #t)
  ;;                CPU: 'auto, 'battery, 'balanced or 'performance; quick actions overrides
  ;;                until reboot.
  ;;                (cpu-mode 'auto)
  ;;                What wakes the phone from suspend, besides its keys and alarms.
  ;;                (wake-on '(calls sms))
  ;;                Switch the USB controller off while unplugged, to draw less power in suspend.
  ;;                (usb-runtime-pm? #t)
  ;;                Turn Bluetooth off after this many minutes with no connected devices
  ;;                (#f: never); quick actions overrides until reboot.
  ;;                (bt-auto-off #f)
  ;;                Torch off after this many seconds (#f: never).
  ;;                (torch-timeout 60)
  ;;                Shaking twice: 'torch, or a shell command (a string).
  ;;                (shake-torch? #t)
  ;;                (shake-action 'torch)
  ;;                The camera button's triple press: a shell command.
  ;;                (camera-triple-press "pro1x-camera-open")
  ;;                Apps, by Wayland app_id (swaymsg -t get_tree): portrait or landscape while
  ;;                focused, fullscreen when opened, allowed over the lock screen.
  ;;                (portrait-apps '("org.gnome.Calls" "org.gnome.Snapshot"))
  ;;                (landscape-apps '())
  ;;                Apps that turn with the phone while focused, whatever the rotation mode.
  ;;                (sensor-apps '("org.pro1x.Camera"))
  ;;                (fullscreen-apps '("org.gnome.Calls" "org.pro1x.Camera" "org.gnome.Snapshot"))
  ;;                (lock-screen-apps '("org.gnome.Calls" "org.pro1x.Camera"))
  ;;                Notification LED: (EVENT COLOUR) or (EVENT COLOUR BLINK-MS); colours "red"
  ;;                "green" "blue" "white" or "#RRGGBB"; unlisted events keep feedbackd's.  More
  ;;                events: "message-missed-email", "message-missed-notification",
  ;;                "notification-missed-generic", "battery-caution".
  ;;                (notification-leds
  ;;                 '(("message-missed-sms" "blue") ("message-missed-instant" "blue")
  ;;                   ("phone-missed-call" "#8000FF") ("bell-terminal" "white")))
  ;;                Battery LED: breathing while charging, steady when full or at the limit, a
  ;;                blip every 4 s at or below low-battery-level %; #f turns one off.
  ;;                (charging-led "#FFA000")
  ;;                (charged-led "#00FF00")
  ;;                (low-battery-led "#FF4000")
  ;;                (low-battery-level 15)
  ;;                LED while blank but not locked: (COLOUR LEVEL), level 0-255, or #f.
  ;;                (unlocked-led '("white" 6))
  ;;                LED while suspended, steady: (COLOUR LEVEL), or #f.
  ;;                (sleep-led '("#00FFFF" 6))
  ;;                Console and debugging: fbcon rotation (0-3), USB serial console on ttyGS0,
  ;;                verbose kernel log.
  ;;                (console-rotation #f)
  ;;                (serial-enable? #f)
  ;;                (verbose? #f)
  ;;                )))
  ;;    The port's other services, also inside modify-services.  Each needs its module
  ;;    in use-modules: (fxtec-pro1x services keyboard), and usb-network, modem, sensors,
  ;;    boot, audio, waydroid, camera, snapshots.
  ;;    (pro1x-boot-menu-service-type
  ;;     config => (pro1x-boot-menu-configuration
  ;;                (inherit config)
  ;;                U-Boot's menu at each boot.  Any whole number: seconds before it boots
  ;;                the current system; 0: no menu, it boots at once, so an older generation
  ;;                cannot be chosen; -1: no autoboot, it waits for a key, after a crash or
  ;;                a remote reboot too.  Takes effect at the next deploy, then boot; no reflash.
  ;;                (delay 15)
  ;;                Older generations in that menu, besides the current one.  Leave at 4:
  ;;                the same number is built into U-Boot, and changing that one needs a
  ;;                new flash.
  ;;                (generations 4)))
  ;;    (pro1x-boot-success-service-type
  ;;     config => (pro1x-boot-success-configuration
  ;;                (inherit config)
  ;;                Marks the boot slot as good after a boot.
  ;;                (qbootctl-package qbootctl)))  ; in (fxtec-pro1x packages misc)
  ;;    (pro1x-audio-service-type
  ;;     config => (pro1x-audio-configuration
  ;;                (inherit config)
  ;;                UCM profiles and the voice call helper.
  ;;                (audio-package pro1x-audio)))  ; in (fxtec-pro1x packages audio)
  ;;    (pro1x-keyboard-service-type
  ;;     config => (pro1x-keyboard-configuration
  ;;                (inherit config)
  ;;                The hardware keyboard's layout in Sway and Phosh; quick actions'
  ;;                Keymap shows it.  The figure there is drawn for us and us intl.
  ;;                (xkb-layout "us")
  ;;                (xkb-variant "intl")
  ;;                (xkb-options "compose:caps")
  ;;                ' then c types ç instead of ć (the dead ' of us intl, and Compose ' c).
  ;;                Takes effect at the next login.
  ;;                (cedilla? #f)
  ;;                (backlight-timeout 60)))     ; seconds, #f: never
  ;;    (pro1x-usb-network-service-type
  ;;     config => (pro1x-usb-network-configuration
  ;;                (inherit config)
  ;;                (address "172.16.42.1")      ; the phone over USB
  ;;                (prefix 24)))
  ;;    (waydroid-service-type
  ;;     config => (waydroid-configuration
  ;;                (inherit config)
  ;;                (autostart? #f)              ; #t: Android starts at login
  ;;                Android's storage seen from the phone, owned by user (#f: not shown),
  ;;                and the phone's folders shown in Android, both sides writing
  ;;                ((SOURCE . TARGET); SOURCE in the user's home or absolute).
  ;;                Multisampled render-to-texture (cheap MSAA): hidden (#f) because the
  ;;                Adreno 610's small tile memory makes such passes take seconds a frame;
  ;;                apps then draw without MSAA.  #t shows it again.
  ;;                (gpu-multisample? #f)
  ;;                Mesa's tiled rendering (#t, its default), or untiled (#f): worth a try
  ;;                when an Android app with 3D elements is very slow (some 3D elements may
  ;;                then not be drawn).
  ;;                (gpu-tiling? #t)
  ;;                Apps (package names) rendered untiled while the rest stays tiled: the
  ;;                way to speed up one slow 3D app without untiling all of Android.
  ;;                (untiled-apps (quote ()))
  ;;                Limits on Android against a runaway app: memory ("3G", #f: none), the
  ;;                cores it may use (4: the four slower ones, #f: all), and its CPU priority
  ;;                (quote normal), (quote low), (quote lowest).  Quick actions' Waydroid menu
  ;;                changes them until reboot.  The GPU cannot be limited this way.
  ;;                (memory-limit #f)
  ;;                (cpu-cores #f)
  ;;                (cpu-priority (quote normal))
  ;;                Bluetooth LE in Android through the phone's adapter (phone keys, sensors;
  ;;                no audio), and the phone's GPS position for Android apps.
  ;;                (bluetooth? #t)
  ;;                (gps? #t)
  ;;                (user "user")
  ;;                (storage-view "/mnt/waydroid")
  ;;                (shared-folders '(("Documents" . "Documents") ("Downloads" . "Download")
  ;;                                  ("Music" . "Music") ("Pictures" . "Pictures")
  ;;                                  ("Videos" . "Movies") ("/tmp" . "tmp")))))
  ;;    Or (delete waydroid-service-type): no Waydroid.
  ;;    (pro1x-geoclue-service-type        ; (fxtec-pro1x services geoclue)
  ;;     config => (pro1x-geoclue-configuration
  ;;                (inherit config)
  ;;                Where the Wi-Fi networks seen are sent for a position, only while
  ;;                quick actions' "Wi-Fi positioning" is on (off by default).
  ;;                (url "https://api.beacondb.net/v1/geolocate")))
  ;;    (pro1x-modem-service-type
  ;;     config => (pro1x-modem-configuration
  ;;                (inherit config)
  ;;                (verbose? #f)
  ;;                (volte? #t)
  ;;                (xtra? #t)))     ; download GPS orbit data daily, for faster GPS fixes
  ;;    (pro1x-sensors-service-type
  ;;     config => (pro1x-sensors-configuration
  ;;                (inherit config)
  ;;                (autostart? #t)
  ;;                (accel-mount-matrix "-1, 0, 0; 0, -1, 0; 0, 0, 1")
  ;;                (disable-recovery? #t)       ; no ADSP restart loop after a crash
  ;;                ;; Platform properties the ADSP asks for by name.
  ;;                (properties '(("hw_platform" . "QRD")))
  ;;                ;; Only to replace them: the sensor configuration tree, a directory
  ;;                ;; (default device/hexagonfs in the channel), and the daemon's package.
  ;;                ;; (hexagonfs (local-file "hexagonfs" #:recursive? #t))
  ;;                ;; (hexagonrpcd-package hexagonrpcd)   ; in (fxtec-pro1x packages misc)
  ;;                ))
  ;;    (pro1x-camera-service-type          ; (fxtec-pro1x services camera)
  ;;     config => (pro1x-camera-configuration
  ;;                (inherit config)
  ;;                (jpeg-quality 98)            ; the camera app's photos, 1-100
  ;;                Kept in the background after login and once closed, for a quick start;
  ;;                meanwhile the camera is closed and no sensor or timer runs.
  ;;                (standby? #t)))
  ;;    (pro1x-snapshots-service-type       ; (fxtec-pro1x services snapshots)
  ;;     config => (pro1x-snapshots-configuration
  ;;                (inherit config)
  ;;                Snapshots of /home on btrfs (btrbk): when to look for changes (cron),
  ;;                keep all of the last day, then one a day for 7 days and one a week
  ;;                for 3 weeks.
  ;;                (schedule "0 * * * *")
  ;;                (preserve-min "1d")
  ;;                (preserve "7d 3w")))
  ;;
                        )))))
  ;; The keyboard's scan interval while a key is held, in ms (default 5):
  ;; shorter catches quicker taps, longer avoids doubled letters.
  ;; (kernel-arguments (cons "pro1x_aw9523_kbd.poll_ms=5"
  ;;                         (operating-system-user-kernel-arguments base)))
  (timezone "Europe/Paris"))
