;;; fxtec-pro1x/services/hardware.scm — core hardware service type
;;;
;;; Translates modules/hardware.nix.  In Guix the kernel, bootloader and
;;; firmware live in the operating-system record rather than a service, so
;;; pro1x-hardware-service-type handles what CAN be a service:
;;;
;;;   • udev rules (cameras, haptics, slider)
;;;   • kernel parameters
;;;   • feedbackd group
;;;   • optional USB serial getty
;;;   • touch calibration matrix for display gaps
;;;   • double tap to wake the panel (pro1x-doubletap), double-tap-wake?;
;;;   • shake to toggle the torch (pro1x-shake-torch), shake-torch?,
;;;     shake-action;
;;;   • app rules for Sway: portrait-apps, landscape-apps, fullscreen-apps,
;;;     lock-screen-apps; the camera button (camera-triple-press);
;;;   • torch safety: a flash LED left on is switched off after torch-timeout
;;;     seconds (default 60), whoever turned it on;
;;;   • charge limit: stop charging at charge-limit percent, resume at or
;;;     below charge-resume (hysteresis, as Android's charge-limit tools
;;;     do), through pro1x_charger_icl's charge_enable (kernel patch
;;;     pro1x-charge-control).  USB keeps powering the phone meanwhile.
;;;     The percentage is estimated from voltage, which drops when charging
;;;     stops: keep the gap wider than that drop (not measured yet);
;;;   • charger feedback: plugging a charger
;;;     buzzes once when it charges, twice when the charge limit holds it
;;;     off; the charge-limit service, through pro1x-vibrate (no session or
;;;     feedbackd needed, so Sway and Phosh alike; Phosh 0.56 does not buzz
;;;     on its own).  Not in suspend, where nothing runs;
;;;   • light or dark themes: not here; Phosh sets them in dconf, Sway reuses it;
;;;   • lock screen keyboard (lock-keyboard, 'dark or 'light): /etc/pro1x/lock.conf;
;;;   • on-screen keyboard: word completion dictionaries (keyboard-languages),
;;;     English always, and layouts (keyboard-layouts), independent of them;
;;;   • browsers fitted to portrait (browser-fit?, default #t): pro1x-browser-fit;
;;;   • on-screen keyboard haptics (keyboard-haptics?, default #t): feedbackd theme;
;;;   • vibration strength (vibration-level, default 80): the motor's sustained
;;;     drive level, a udev rule; calls and messages vibrate at full strength
;;;     and longer than feedbackd's default (its device theme);
;;;   • blank and lock after idle (blank-after, lock-after): GSettings defaults
;;;     for Phosh (idle-delay, lock-delay; a value set in GNOME Settings
;;;     wins) and /etc/pro1x/dim.conf for Sway (pro1x-idle --sway, swaylock);
;;;   • NFC: neard from boot, on the system bus for pro1x-nfc (the NFC
;;;     wallet), and nfctool; the radio itself stays as rfkill leaves it;
;;;   • notification LED colours (notification-leds): a feedbackd device
;;;     theme, share/feedbackd/themes/fxtec,pro1x.json in the system profile,
;;;     which feedbackd loads for its default theme on this phone.
;;;     Default: messages blue, missed calls purple, terminal bell white.
;;;     In config.scm, (notification-leds '(("message-missed-sms" "green")
;;;     ("phone-missed-call" "#FF8000" 1000))) replaces that list.  Events: battery-caution,
;;;     message-missed-email, -instant, -notification, -sms,
;;;     notification-missed-generic, phone-missed-call;
;;;   • battery on the notification LED (charging-led, charged-led,
;;;     low-battery-led, low-battery-level): dim yellow breathing while
;;;     charging, steady green once full or held at the charge limit, a
;;;     short red blip every 4 s on low battery; feedbackd's notification
;;;     patterns take precedence;
;;;   • idle dimming of the panel: /etc/pro1x/dim.conf, read by pro1x-idle
;;;     and pro1x-dim (pro1x-sway-config) in the Sway and Phosh sessions.
;;;     In config.scm:
;;;       (modify-services (operating-system-user-services base)
;;;         (pro1x-hardware-service-type
;;;          config => (pro1x-hardware-configuration
;;;                     (inherit config) (dim-after 120) (dim-level 10))))
;;;
;;; The operating-system record in systems/ provides the kernel, firmware and
;;; bootloader directly — see systems/minimal.scm.

(define-module (fxtec-pro1x services hardware)
  #:use-module (fxtec-pro1x files)
  #:use-module (fxtec-pro1x packages misc)  ; pro1x-doubletap
  #:use-module (fxtec-pro1x packages sensors) ; monitor-sensor
  #:use-module (fxtec-pro1x packages nfc)   ; neard
  #:use-module (gnu services dbus)          ; dbus-root-service-type
  #:use-module (gnu packages linux)         ; kmod
  #:use-module (gnu services)
  #:use-module ((ice-9 regex) #:select (regexp-quote))
  #:use-module (gnu packages base)          ; coreutils
  #:use-module ((gnu packages gawk) #:select (gawk))
  #:use-module (gnu packages bash)          ; bash-minimal
  #:use-module (gnu packages hunspell)      ; word completion dictionaries
  #:use-module ((gnu packages window-management) #:select (swayfx))
  #:use-module (gnu services base)
  #:use-module (gnu services shepherd)
  #:use-module (gnu system accounts)
  #:use-module (gnu system shadow)
  #:use-module (guix build-system trivial)
  #:use-module (guix gexp)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (guix packages)
  #:use-module (guix records)
  #:use-module (guix diagnostics)            ; formatted-message
  #:use-module (guix i18n)                   ; G_
  #:use-module (ice-9 match)
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-13)                ; string-every
  #:use-module (srfi srfi-34)                ; raise
  #:export (pro1x-hardware-configuration
            pro1x-hardware-configuration?
            make-pro1x-hardware-configuration
            pro1x-hardware-service-type
            pro1x-clock-shepherd-service))

(define-record-type* <pro1x-hardware-configuration>
  pro1x-hardware-configuration make-pro1x-hardware-configuration
  pro1x-hardware-configuration?
  ;; Display gap (rows to black out at top/bottom for rounded corners / dead rows)
  (display-top-gap    pro1x-hardware-display-top-gap    (default 0))
  (display-bottom-gap pro1x-hardware-display-bottom-gap (default 0))
  ;; Enable USB serial gadget console (ttyGS0) as rescue line
  (serial-enable?     pro1x-hardware-serial-enable?     (default #f))
  ;; Extra kernel verbosity (earlycon, ignore_loglevel)
  (verbose?           pro1x-hardware-verbose?           (default #f))
  ;; fbcon rotation: 0 portrait, 1 clockwise, 2 upside-down, 3 CCW
  (console-rotation   pro1x-hardware-console-rotation   (default #f))
  ;; Dim the panel after this many seconds without input (#f: never), to
  ;; this percentage of its maximum brightness.
  (dim-after          pro1x-hardware-dim-after          (default 150))
  (dim-level          pro1x-hardware-dim-level          (default 20))
  ;; Blank the panel after this many seconds without input, and lock this
  ;; many seconds after blanking (0: when it blanks; #f: never lock).
  ;; 60 s was too short in Phosh and Sway (author, 2026-10-30); dimming
  ;; comes 30 s before the blank.
  (blank-after        pro1x-hardware-blank-after        (default 180))
  (lock-after         pro1x-hardware-lock-after         (default 120))
  ;; Light or dark themes are set in Phosh, which writes into dconf; Sway
  ;; reuses it.  (A default here was not seen by the GTK portal.)
  ;; A short vibration on each on-screen keyboard key (stevia), in
  ;; feedbackd's quiet and full profiles (author).
  (keyboard-haptics?  pro1x-hardware-keyboard-haptics?  (default #t))
  ;; The vibration motor's sustained drive level, 1-127 (aw86224 drv2_lvl;
  ;; stock 59): every vibration is stronger with it, and the motor warms
  ;; more.  80: calls and texts were too weak at 59 (author, 2026-11-06).
  (vibration-level    pro1x-hardware-vibration-level    (default 80))
  ;; Word completion dictionaries to install besides English, which is
  ;; always there: '("fr"), any of "fr" "de" "it" (%pro1x-keyboard-languages).
  ;; Spanish has no dictionary in Guix.  Which of them are combined is chosen
  ;; in quick actions; all at first.
  (keyboard-languages pro1x-hardware-keyboard-languages (default '()))
  ;; The on-screen keyboard's layouts (xkb names), independent of the
  ;; dictionaries: '("us" "fr").  The first shows at first.
  (keyboard-layouts   pro1x-hardware-keyboard-layouts   (default '("us")))
  ;; At each Sway login, width rules and the portrait user agent extension
  ;; in every LibreWolf, IceCat and Firefox profile (pro1x-browser-fit).  #f
  ;; adds nothing more; what it added stays until removed by hand.
  (browser-fit?       pro1x-hardware-browser-fit?       (default #t))
  ;; The lock screen's on-screen keyboard (Sway, gtklock): 'dark or 'light.
  (lock-keyboard      pro1x-hardware-lock-keyboard      (default 'dark))
  ;; Wake the panel with a double tap while it is off.
  (double-tap-wake?   pro1x-hardware-double-tap-wake?   (default #t))
  ;; Stop charging at this battery percentage (#f: charge to full), and
  ;; charge again at or below charge-resume.  For good; quick actions
  ;; override it until reboot.
  (charge-limit       pro1x-hardware-charge-limit       (default 85))
  (charge-resume      pro1x-hardware-charge-resume      (default 80))
  ;; Stay awake while charging, so a charge limit is seen in time even in
  ;; suspend (kernels with the awake_charging switch: 7.3 with moWerk's
  ;; charger patches); #f lets the phone sleep while it charges.
  (charging-awake?    pro1x-hardware-charging-awake?    (default #t))
  ;; Suspend after this many minutes locked; #f: never on its own (Sway).
  ;; Quick actions (Auto-sleep) override it until reboot.
  (auto-sleep         pro1x-hardware-auto-sleep         (default #f))
  ;; A swap file of this size, /swap/swapfile (a btrfs subvolume of its
  ;; own, outside the home snapshots), made at the first boot that asks for
  ;; it: room for memory that apps leave idle.  #f: no
  ;; swap (a file already made stays until removed by hand).
  (swap-size          pro1x-hardware-swap-size          (default "8G"))
  ;; Switch a flash LED (torch) off after this many seconds on; #f: never.
  (torch-timeout      pro1x-hardware-torch-timeout      (default 60))
  ;; The CPU's energy mode (quick actions override it until reboot):
  ;; 'auto (balanced,
  ;; battery while the panel is off or the battery low), 'battery (capped
  ;; frequencies), 'balanced (schedutil, dynamic) or 'performance.
  (cpu-mode           pro1x-hardware-cpu-mode           (default 'auto))
  ;; What may wake the phone from suspend (pro1x-sleep), besides its keys
  ;; and alarms: 'calls (an incoming call), 'sms (a text message, Chatty).
  ;; Internet chats cannot: the network is not a wakeup source.
  (wake-on            pro1x-hardware-wake-on            (default '(calls sms)))
  ;; Switch the USB controller off while unplugged, to draw less power in
  ;; suspend (moWerk: 29-32 mA instead of 40-42).
  (usb-runtime-pm?    pro1x-hardware-usb-runtime-pm?    (default #t))
  ;; Turn Bluetooth off after this many minutes with no connected devices;
  ;; #f: never.  Quick actions overrides it until reboot.
  (bt-auto-off        pro1x-hardware-bt-auto-off        (default #f))
  ;; Shaking the phone twice (pro1x-shake-torch) runs shake-action,
  ;; locked or not: 'torch toggles the torch (torch-timeout still applies),
  ;; a string is a shell command run in the Sway session through pro1x-open
  ;; (so an app in lock-screen-apps opens over the lock screen).
  (shake-torch?       pro1x-hardware-shake-torch?       (default #t))
  (shake-action       pro1x-hardware-shake-action       (default 'torch))
  ;; Apps, by Wayland app_id (Sway; swaymsg -t get_tree shows them).
  ;; Portrait or landscape while focused (the panel turns; Sway rotates
  ;; whole outputs), fullscreen when they open, and allowed to open over
  ;; the lock screen: the session unlocks for them and locks again when
  ;; they lose the focus or close.  What opens them while locked: an
  ;; incoming call (Calls), the camera button, shake-action.
  ;; Not the camera any more: it turns its view with the display and
  ;; uses the whole screen either way (author, 2026-11-02).
  (portrait-apps      pro1x-hardware-portrait-apps
                      (default '("org.gnome.Calls" "org.gnome.Snapshot")))
  (landscape-apps     pro1x-hardware-landscape-apps     (default '()))
  ;; Apps that turn with the phone while focused, whatever the rotation
  ;; mode quick actions set (the sensor's orientation with the keyboard
  ;; closed, landscape with it out); the camera turns its photos the same
  ;; way (author, 2026-11-17).
  (sensor-apps        pro1x-hardware-sensor-apps
                      (default '("org.pro1x.Camera")))
  (fullscreen-apps    pro1x-hardware-fullscreen-apps
                      (default '("org.gnome.Calls" "org.pro1x.Camera"
                                 "org.gnome.Snapshot")))
  ;; Not Snapshot: its gallery shows every earlier photo (2026-11-03).
  (lock-screen-apps   pro1x-hardware-lock-screen-apps
                      (default '("org.gnome.Calls" "org.pro1x.Camera")))
  ;; The camera button in Sway: a triple press runs this shell command
  ;; (pro1x-open; default: the camera), a press in Snapshot takes a picture,
  ;; a single press elsewhere left-clicks where the pointer is (right with
  ;; Fn), held the touchscreen is a touchpad (with Super: a window drag).
  (camera-triple-press pro1x-hardware-camera-triple-press
                       (default "pro1x-camera-open"))
  ;; Notification LED colours, for feedbackd: a list of (EVENT COLOUR) or
  ;; (EVENT COLOUR PERIOD-MS); COLOUR is "red", "green", "blue", "white" or
  ;; "#RRGGBB".  Events not listed keep feedbackd's defaults.  Default
  ;; (author): blue for messages, purple for missed calls, white for the
  ;; terminal bell (foot's [bell], feedbackd's bell-terminal event).
  (notification-leds  pro1x-hardware-notification-leds
                      (default '(("message-missed-sms" "blue")
                                 ("message-missed-instant" "blue")
                                 ("phone-missed-call" "#8000FF")
                                 ("bell-terminal" "white"))))
  ;; The notification LED while charging (breathing), once full or held
  ;; at the charge limit (steady), and on battery at or below
  ;; low-battery-level percent (a short blip every 4 s): "#RRGGBB" or a
  ;; colour name as in notification-leds, #f for off.  Dim, and
  ;; notifications take the LED over.
  (charging-led       pro1x-hardware-charging-led       (default "#FFA000"))
  (charged-led        pro1x-hardware-charged-led        (default "#00FF00"))
  (low-battery-led    pro1x-hardware-low-battery-led    (default "#FF4000"))
  (low-battery-level  pro1x-hardware-low-battery-level  (default 15))
  ;; The LED while the screen is blank but not locked (Sway,
  ;; pro1x-blank-led): (COLOUR LEVEL), COLOUR as above and LEVEL the
  ;; pattern brightness (0-255; 6 is barely visible), or #f for none.
  (unlocked-led       pro1x-hardware-unlocked-led       (default '("white" 6)))
  ;; The LED while suspended (pro1x-sleep): (COLOUR LEVEL), steady; or #f.
  ;; Level 1, the lowest the LED shows; 6 was too bright at night.
  (sleep-led          pro1x-hardware-sleep-led          (default '("#00FFFF" 1))))

;;; Colour names and "#RRGGBB" as "R G B" for multi_intensity, or #f.
(define (led-intensity colour)
  (match colour
    (#f #f)
    ("red" "255 0 0") ("green" "0 255 0") ("blue" "0 0 255")
    ("white" "255 255 255")
    ((? led-colour?)
     (string-join (map (lambda (i)
                         (number->string
                          (string->number (substring colour i (+ i 2)) 16)))
                       '(1 3 5))
                  " "))
    (_ (raise (formatted-message
               (G_ "charging-led/charged-led: ~s is not red, green, blue, \
white, #RRGGBB or #f")
               colour)))))

(define (pro1x-charge-led-program charging charged low low-level)
  ;; Polls the battery every 10 s.  It writes the LED only while it is dark
  ;; or showing its own colour, so feedbackd's notification patterns win and
  ;; ours comes back once they end.  It keeps the pattern trigger feedbackd
  ;; needs: off is a zero pattern, not brightness 0.  ledtrig-pattern ramps
  ;; linearly between entries; a 0 ms entry jumps.
  (program-file
   "pro1x-charge-led"
   #~(begin
       (use-modules (ice-9 rdelim))
       (define led "/sys/class/leds/rgb:status/")
       (define breathe "0 1500 32 1500")              ;charging
       (define steady "32 1000 32 1000")              ;full, held
       (define blip "40 150 40 0 0 4000 0 0")         ;low battery
       (define (read-file file)
         (or (false-if-exception (call-with-input-file file read-line)) ""))
       (define (write-file file value)
         (false-if-exception
          (call-with-output-file file (lambda (port) (display value port)))))
       (define (wanted)                   ;(intensity . pattern) or #f
         (let ((status (read-file "/sys/class/power_supply/battery/status"))
               (pct (string->number
                     (read-file "/sys/class/power_supply/battery/capacity")))
               (held (member (or (read-file
                                  (if (file-exists? "/sys/module/pro1x_charger_icl/parameters/charge_enable")
                                      "/sys/module/pro1x_charger_icl/parameters/charge_enable"
                                      "/sys/class/power_supply/usb/device/charging_enabled"))
                                 "")
                             '("N" "0"))))
           (define (on colour pattern) (and colour (cons colour pattern)))
           (cond ((and (equal? status "Discharging") pct (<= pct #$low-level))
                  (on #$low blip))
                 ((equal? status "Discharging") #f)
                 (held (on #$charged steady))
                 ((equal? status "Charging") (on #$charging breathe))
                 ((member status '("Full" "Not charging")) (on #$charged steady))
                 (else #f))))
       (let loop ((mine #f))              ;what we set, or #f
         (let* ((want (wanted))
                (colour (read-file (string-append led "multi_intensity")))
                (dark? (equal? (read-file (string-append led "brightness")) "0"))
                ;; Still ours: our colour (a breathing LED can read 0).
                (ours? (and mine (equal? colour (car mine)))))
           (cond ((and want (equal? want mine) ours?)
                  (sleep 10) (loop mine))
                 ((and want (or ours? dark?))
                  (write-file (string-append led "multi_intensity") (car want))
                  (write-file (string-append led "pattern") (cdr want))
                  (sleep 10) (loop want))
                 ((and (not want) ours?)
                  (write-file (string-append led "pattern") "0 1000 0 1000")
                  (sleep 10) (loop #f))
                 (else
                  (sleep 10) (loop (and ours? mine)))))))))

(define (pro1x-charge-led-shepherd-service config)
  (let ((charging (led-intensity (pro1x-hardware-charging-led config)))
        (charged (led-intensity (pro1x-hardware-charged-led config)))
        (low (led-intensity (pro1x-hardware-low-battery-led config))))
    (if (or charging charged low)
        (list
         (shepherd-service
          (provision '(pro1x-charge-led))
          (requirement '(udev))
          (documentation "Show charging on the notification LED.")
          (start #~(make-forkexec-constructor
                    (list #$(pro1x-charge-led-program
                             charging charged low
                             (pro1x-hardware-low-battery-level config)))
                    #:log-file "/var/log/pro1x-charge-led.log"))
          (stop #~(make-kill-destructor))
          (respawn? #t)))
        '())))

;;; feedbackd's own LED events and blink periods (data/default.json, 0.8.1),
;;; used when an entry of notification-leds gives no period.
(define %feedbackd-led-periods
  '(("battery-caution" . 5000)
    ("message-missed-email" . 2000)
    ("message-missed-instant" . 1000)
    ("message-missed-notification" . 500)
    ("message-missed-sms" . 2000)
    ("notification-missed-generic" . 500)
    ("phone-missed-call" . 3000)))

(define (led-colour? colour)
  (or (member colour '("red" "green" "blue" "white"))
      (and (= (string-length colour) 7)
           (char=? (string-ref colour 0) #\#)
           (string-every (char-set-union (char-set #\a #\b #\c #\d #\e #\f
                                                   #\A #\B #\C #\D #\E #\F)
                                         char-set:digit)
                         colour 1))))

(define (pro1x-feedbackd-theme-json leds haptics?)
  ;; A feedbackd device theme (named after the device tree compatible) that
  ;; inherits feedbackd's default theme and replaces its LED entries.  Calls
  ;; and messages vibrate harder than the default's (author, 2026-11-06: much
  ;; stronger): calls at full strength (0.5 there), texts three 0.6 s pulses
  ;; (two of 0.5 s), chat messages two 0.3 s (one of 0.15 s).  With
  ;; HAPTICS?, also a short vibration for stevia's key-pressed event, which
  ;; feedbackd's default theme leaves without feedback, and a stronger one
  ;; for button-pressed (Shift, layout keys): the default's 7 ms at 0.2
  ;; ran but could not be felt on this motor (aw86224).  0.6 for 20 ms
  ;; was a little weak (author, 2026-11-01): 0.8 for 25 ms; stronger again
  ;; (author, 2026-11-02): 1.0 for 35 ms.  In the quiet profile, so in quiet
  ;; and full.  The menu swipes and the power key's hold play button-pressed
  ;; too (fbcli, pro1x-gestures and pro1x-power-button).  The lock screen's
  ;; fingerprint (gtklock-fingerprint): one 60 ms buzz for a match, two for
  ;; a finger not recognised (author, 2026-11-18).  NFC (pro1x-nfc-feedback,
  ;; author, 2026-11-24): blue blinking while the phone polls, purple while
  ;; it listens, yellow and a 35 ms buzz for a tag detected, green and a
  ;; 150 ms buzz for one read.
  (define nfc-leds
    (map (match-lambda
           ((event colour period)
            (format #f "        { \"event-name\": ~s, \"type\": \"Led\",
          \"color\": ~s, \"frequency\": ~a }"
                    event colour period)))
         '(("nfc-polling" "#0000ff" 2000)
           ("nfc-listening" "#8000ff" 1000)
           ("nfc-detected" "#ffa000" 4000)
           ("nfc-read" "#00ff00" 1000))))
  (define (entry spec)
    (match spec
      ((event colour . rest)
       (unless (led-colour? colour)
         (raise (formatted-message
                 (G_ "notification-leds: ~s: colour ~s is not red, green, \
blue, white or #RRGGBB")
                 event colour)))
       (let ((period (match rest
                       ((p) p)
                       (() (or (assoc-ref %feedbackd-led-periods event) 1000)))))
         (format #f "        { \"event-name\": ~s, \"type\": \"Led\",
          \"color\": ~s, \"frequency\": ~a }"
                 event colour period)))))
  (string-append
   "{\n  \"name\": \"fxtec,pro1x\",\n  \"parent-name\": \"default\",\n"
   "  \"profiles\": [\n    { \"name\": \"silent\",\n      \"feedbacks\": [\n"
   (string-join (append (map entry leds) nfc-leds) ",\n")
   "\n      ]\n    }"
   ",\n    { \"name\": \"quiet\",\n      \"feedbacks\": [
        { \"event-name\": \"phone-incoming-call\", \"type\": \"VibraPeriodic\",
          \"magnitude\": 1.0, \"duration\": 1000 },
        { \"event-name\": \"message-new-sms\", \"type\": \"VibraPattern\",
          \"magnitudes\": [1.0, 0.0, 1.0, 0.0, 1.0],
          \"durations\": [600, 150, 600, 150, 600] },
        { \"event-name\": \"message-new-instant\", \"type\": \"VibraPattern\",
          \"magnitudes\": [1.0, 0.0, 1.0], \"durations\": [300, 120, 300] },
        { \"event-name\": \"fingerprint-match\", \"type\": \"VibraPattern\",
          \"magnitudes\": [1.0], \"durations\": [60] },
        { \"event-name\": \"fingerprint-nomatch\", \"type\": \"VibraPattern\",
          \"magnitudes\": [1.0, 0.0, 1.0], \"durations\": [60, 90, 60] },
        { \"event-name\": \"nfc-detected\", \"type\": \"VibraPattern\",
          \"magnitudes\": [1.0], \"durations\": [35] },
        { \"event-name\": \"nfc-read\", \"type\": \"VibraPattern\",
          \"magnitudes\": [1.0], \"durations\": [150] }"
   (if haptics?
       ",
        { \"event-name\": \"key-pressed\", \"type\": \"VibraPattern\",
          \"magnitudes\": [1.0], \"durations\": [35] },
        { \"event-name\": \"button-pressed\", \"type\": \"VibraPattern\",
          \"magnitudes\": [1.0], \"durations\": [35] }"
       "")
   "\n      ]\n    }"
   "\n  ]\n}\n"))

(define (pro1x-feedbackd-theme config)
  ;; Always a theme: the call and message vibrations are in it.
  (match (list (pro1x-hardware-notification-leds config)
               (pro1x-hardware-keyboard-haptics? config))
    ((leds haptics?)
     (let ((json (plain-file "pro1x-feedbackd-theme.json"   ;no "," in store names
                             (pro1x-feedbackd-theme-json leds haptics?))))
       (list
        (package
          (name "pro1x-feedbackd-theme")
          (version "0.1")
          (source #f)
          (build-system trivial-build-system)
          (arguments
           (list
            #:modules '((guix build utils))
            #:builder
            #~(begin
                (use-modules (guix build utils))
                (let ((dir (string-append #$output "/share/feedbackd/themes")))
                  (mkdir-p dir)
                  (copy-file #$json (string-append dir "/fxtec,pro1x.json"))))))
          (home-page "https://git.sr.ht/~mlaparie/fxtec-pro1x-guix")
          (synopsis "Pro1X notification LED colours for feedbackd")
          (description "feedbackd device theme with the notification LED
colours from the system configuration.")
          (license license:gpl3+)))))))

(define (pro1x-udev-rules config)
  ;; Returns a file-like object: the base rules, the vibration motor's drive
  ;; level (a module parameter, set when the module loads), the USB
  ;; controller's runtime PM, and a touch calibration matrix rule when
  ;; display gaps are configured.
  (define (vibration-rule)
    (let ((level (pro1x-hardware-vibration-level config)))
      (unless (and (integer? level) (<= 1 level 127))
        (raise (formatted-message
                (G_ "vibration-level: ~s is not an integer from 1 to 127")
                level)))
      (string-append
       "ACTION==\"add\", SUBSYSTEM==\"module\", KERNEL==\"aw86224\","
       " ATTR{parameters/drv2_lvl}=\"" (number->string level) "\"\n"
       ;; At bind: the driver's probe resets power/control to "on" (moWerk's
       ;; 70-qx1050-usb-runtime-pm.rules).
       (if (pro1x-hardware-usb-runtime-pm? config)
           (string-append
            "ACTION==\"bind\", SUBSYSTEM==\"platform\", DRIVER==\"dwc3\","
            " ATTR{power/control}=\"auto\"\n")
           ""))))
  ;; The base file's text, then EXTRA: mixed-text-file would put the base
  ;; file's store path there instead (2026-11-06: generation 3 had only the
  ;; path and the vibration rule).
  (define (rules-file extra)
    (computed-file "60-pro1x.rules"
      #~(begin
          (use-modules (ice-9 textual-ports))
          (call-with-output-file #$output
            (lambda (port)
              (display (call-with-input-file #$base get-string-all) port)
              ;; The rear camera module's EEPROM (lens shading, for the
              ;; camera app's photos): at24 makes it readable by root only.
              (display (string-append
                        "ACTION==\"bind\", SUBSYSTEM==\"i2c\","
                        " DRIVER==\"at24\", KERNEL==\"2-0050\", RUN+=\""
                        #$(file-append coreutils "/bin/chmod")
                        " 0444 /sys%p/eeprom\"\n")
                       port)
              ;; The NFC controller's nci_cmd node (pro1x-nfc-replay.patch):
              ;; writable by the radio group (netdev), as rfkill is, so
              ;; pro1x-nfc-listen can set LA_NFCID1 and enter listen mode to
              ;; replay a badge's UID.  The group, then the mode.
              (display (string-append
                        "ACTION==\"bind\", SUBSYSTEM==\"i2c\","
                        " DRIVER==\"nxp-nci_i2c\", KERNEL==\"1-0028\", RUN+=\""
                        #$(file-append coreutils "/bin/chgrp")
                        " netdev /sys%p/nci_cmd\", RUN+=\""
                        #$(file-append coreutils "/bin/chmod")
                        " 0660 /sys%p/nci_cmd\"\n")
                       port)
              (display #$extra port))))))
  (define base
    (local-file (repository-file "device/udev/60-pro1x.rules")
                "60-pro1x-base.rules"))
  (let* ((top    (pro1x-hardware-display-top-gap    config))
         (bottom (pro1x-hardware-display-bottom-gap config))
         (gap?   (> (+ top bottom) 0)))
    (if gap?
        (let* ((even   (lambda (g) (- g (modulo g 2))))
               (gtop   (even top))
               (gbot   (even bottom))
               (active (- 2160 gtop gbot))
               (scale  (exact->inexact (/ 2160 active)))
               (offset (exact->inexact (/ (- gtop) active)))
               (touch-rule
                (string-append
                 "ACTION!=\"remove\", SUBSYSTEM==\"input\","
                 " ENV{ID_INPUT_TOUCHSCREEN}==\"1\","
                 " ENV{LIBINPUT_CALIBRATION_MATRIX}=\""
                 "1 0 0 0 " (number->string scale) " " (number->string offset) "\"\n")))
          (rules-file (string-append touch-rule (vibration-rule))))
        (rules-file (vibration-rule)))))

;;; The clock from the RTC.  The PMIC's RTC keeps running but Linux cannot
;;; set it (TrustZone; moWerk's SailfishOS notes), so the clock came up in
;;; 1970 until NTP stepped it, and not at all without network.  Keep the
;;; offset between real time and the RTC: saved when the service stops (at
;;; shutdown), applied at boot.  Only a time after 2025 counts as real, so a
;;; boot without network never saves a 1970 offset.  The first boot after a
;;; flash has no offset yet.
;;;
;;; State: on the phone 2026-11-03: the 10-minute save and the save on stop.
(define pro1x-clock-script
  (mixed-text-file
   "pro1x-clock"
   "#!" (file-append bash-minimal "/bin/sh") "
PATH=" coreutils "/bin
rtc=/sys/class/rtc/rtc0/since_epoch
state=/var/lib/pro1x-clock/offset
real=1735689600   # 2025-01-01: anything earlier is not a real time
[ -r \"$rtc\" ] || { echo \"pro1x-clock: no $rtc\"; exit 0; }
# The PMIC RTC starts again from 0 at each boot here (2026-11-02: it read
# 7 min at 7 min of uptime), so an offset alone gave the previous boot's
# time (after a hard reboot: the 29 Oct one).  Saved: the time and the RTC
# reading together (every 10 min, and at shutdown); at boot, an RTC behind
# its saved reading has been reset, and the time is the saved one plus
# the RTC since this boot (late by the time the phone was off, until ntpd).
case \"$1\" in
  restore)
    [ -r \"$state\" ] || { echo 'pro1x-clock: nothing saved yet'; exit 0; }
    now=$(date +%s)
    [ \"$now\" -ge \"$real\" ] && { echo 'pro1x-clock: clock already set'; exit 0; }
    set -- $(cat \"$state\"); n=$(cat \"$rtc\")
    if [ $# -lt 2 ]; then t=$(( n + $1 ))          # old format: an offset
    elif [ \"$n\" -ge \"$2\" ]; then t=$(( $1 + n - $2 ))   # RTC kept counting
    else t=$(( $1 + n )); fi                    # RTC reset at boot
    date -u -s \"@$t\" >/dev/null && echo \"pro1x-clock: clock set: $(date -u)\" ;;
  save)
    now=$(date +%s)
    [ \"$now\" -ge \"$real\" ] || { echo 'pro1x-clock: clock not set, not saved'; exit 0; }
    mkdir -p \"${state%/*}\"
    echo \"$now $(cat \"$rtc\")\" > \"$state.new\" && sync \"$state.new\" &&
        mv \"$state.new\" \"$state\" && sync \"${state%/*}\" ;;
  run)
    # The service, once the clock is set: save every 10 minutes.
    while sleep 600; do /bin/sh \"$0\" save; done ;;
esac
"))

(define (pro1x-doubletap-shepherd-service config)
  (if (pro1x-hardware-double-tap-wake? config)
      (list
       (shepherd-service
        (provision '(pro1x-doubletap))
        (requirement '(udev))
        (documentation "Wake the panel with a double tap on the touchscreen.")
        (start
         #~(lambda args
             ;; uinput is a module; the power-key device needs /dev/uinput.
             (system* #$(file-append kmod "/bin/modprobe") "uinput")
             ((make-forkexec-constructor
               (list #$(file-append pro1x-doubletap "/bin/pro1x-doubletap"))
               #:log-file "/var/log/pro1x-doubletap.log")
              args)))
        (stop #~(make-kill-destructor))
        (respawn? #t)))
      '()))

(define pro1x-pocket-program
  ;; /run/pro1x-pocket exists while the proximity sensor sees something
  ;; near (ssccli, from the ADSP): pro1x-doubletap does
  ;; not wake the panel then, so a phone in a pocket stays dark.  In Sway,
  ;; near for 1 s (5 s with the keyboard out), the panel goes off
  ;; (author, 2026-10-31: a covered phone kept its screen on); away again,
  ;; touch comes back, and the panel too if it was on before.  During calls
  ;; pro1x-call-watch also lights the panel when the phone leaves the ear.
  ;; Not while a stream shows the panel with Keep screen on (a notification
  ;; says so once); only the panel goes off, so a stream's own screen goes on.
  (program-file
   "pro1x-pocket"
   #~(begin
       (use-modules (ice-9 popen) (ice-9 rdelim) (ice-9 ftw) (ice-9 match)
                    (ice-9 textual-ports) (srfi srfi-1))
       (define flag "/run/pro1x-pocket")
       (define swaymsg #$(file-append swayfx "/bin/swaymsg"))
       ;; Reap the delayed-blanking children.  (Not SIGCHLD ignored: then
       ;; system* fails with "No child processes", which crashed the
       ;; service at start, 2026-10-31.)
       (define (reap!)
         (let loop ()
           (match (false-if-exception (waitpid WAIT_ANY WNOHANG))
             ((pid . _) (unless (zero? pid) (loop)))
             (_ #t))))
       (define (live-socket? f)         ;sway-ipc.UID.PID.sock, PID alive
         (match (string-split f #\.)
           ((_ _ pid _) (file-exists? (string-append "/proc/" pid)))
           (_ #f)))
       (define (sway-sockets)           ;every running Sway's IPC socket
         (append-map
          (lambda (uid)
            (map (lambda (f) (string-append "/run/user/" uid "/" f))
                 (or (scandir (string-append "/run/user/" uid)
                              (lambda (f) (and (string-prefix? "sway-ipc." f)
                                               (live-socket? f))))
                     '())))
          (or (scandir "/run/user" (lambda (f) (string->number f))) '())))
       (define (sway! command)
         (for-each (lambda (sock)
                     (system* swaymsg "-s" sock command))
                   (sway-sockets)))
       (define blanked "/run/pro1x-pocket-blanked") ;we turned it off
       (define (keyboard-out?)          ;evtest --query: 10 while slid out
         (= 10 (status:exit-val
                (system* #$(file-append evtest "/bin/evtest") "--query"
                         "/dev/input/pro1x-slider" "EV_SW" "SW_KEYPAD_SLIDE"))))
       (define (outputs-say? text)      ;in any Sway's get_outputs
         (any (lambda (sock)
                (let* ((port (open-pipe* OPEN_READ swaymsg "-s" sock
                                         "-t" "get_outputs" "-r"))
                       (outputs (get-string-all port)))
                  (close-pipe port)
                  (string-contains outputs text)))
              (sway-sockets)))
       (define (panel-on?)              ;any Sway output powered on
         (outputs-say? "\"power\": true"))
       (define (read-file file)
         (false-if-exception
          (string-trim-both (call-with-input-file file get-string-all))))
       ;; The stream shows the panel itself, with Keep screen on (caffeine,
       ;; which the stream turns on): near does not blank then, or the
       ;; picture would stop (author, 2026-11-21).  A stream of a screen of
       ;; its own (a HEADLESS output, the client screen) goes on in the dark,
       ;; since only the panel is turned off.  Returns the stream's pid.
       (define (panel-streamed)
         (any (lambda (uid)
                (let* ((rt (string-append "/run/user/" uid "/"))
                       ;; wl-cast, tried beside pro1x-stream, likewise.
                       (pid (or (read-file (string-append rt "pro1x-stream.pid"))
                                (read-file (string-append rt "wl-cast.pid")))))
                  (and pid
                       ;; Paused for a call picked up (pro1x-call-watch).
                       (not (file-exists? (string-append rt "pro1x-call-paused")))
                       (equal? "on" (read-file (string-append rt "pro1x-caffeine")))
                       (false-if-exception (begin (kill (string->number pid) 0) #t))
                       (not (outputs-say? "\"HEADLESS-"))
                       pid)))
              (or (scandir "/run/user" string->number) '())))
       (define told "/run/pro1x-pocket-told") ;the stream already told
       (define (set-near! near?)
         (if near?
             ;; The flag holds this near's stamp: only the timer of the
             ;; latest near may blank.  (Without it, near, away, near
             ;; again, as a scrolling finger does, let the first near's
             ;; timer blank early: author, 2026-10-31.)
             (let ((stamp (number->string (get-internal-real-time))))
               (call-with-output-file flag
                 (lambda (port) (display stamp port)))
               ;; A moment later, still near: off, and no touch input.  1 s
               ;; with the keyboard closed, 5 s slid out: a phone is rarely
               ;; pocketed with it out, and a finger scrolling near the
               ;; sensor (which reads near too) is not held there 5 s
               ;; (author).  Note whether the panel was on, to light it
               ;; again when away.
               (when (zero? (primitive-fork))
                 (sleep (if (keyboard-out?) 5 1))
                 (when (equal? stamp
                               (false-if-exception
                                (call-with-input-file flag get-string-all)))
                   (match (panel-streamed)
                     (#f
                      (when (panel-on?)
                        (close-port (open-output-file blanked)))
                      (sway! "input 1046:9286:Goodix_Capacitive_TouchScreen events disabled")
                      ;; Blanking hides the Sway menus (pro1x-menu hide-all).
                      (sway! "[app_id=\"^(quickactions|launcher|windowswitcher)$\"] move scratchpad")
                      (sway! "[app_id=\"^powermenu$\"] kill")
                      (sway! "output DSI-1 power off"))
                     (pid                ;once per stream
                      (unless (equal? pid (read-file told))
                        (call-with-output-file told
                          (lambda (port) (display pid port)))
                        (sway! "exec notify-send 'Screen kept on' 'The proximity sensor does not blank it while the stream shows it.'")))))
                 (primitive-_exit 0)))
             (begin
               (false-if-exception (delete-file flag))
               ;; Back as it was: on if it was on (a lock screen stays
               ;; locked, it is only lit again), with touch; a panel left
               ;; dark keeps touch off (the lock screen took taps with the
               ;; screen off, author, 2026-10-31).
               (cond ((file-exists? blanked)
                      (false-if-exception (delete-file blanked))
                      (sway! "output * power on")
                      (sway! "input 1046:9286:Goodix_Capacitive_TouchScreen events enabled"))
                     ((panel-on?)
                      (sway! "input 1046:9286:Goodix_Capacitive_TouchScreen events enabled"))))))
       (set-near! #f)
       ;; The sensor straight from the ADSP (ssccli), not through
       ;; iio-sensor-proxy: there changes came late, or not at all, and not
       ;; to every client (2026-11-01: blanking after varying delays, or
       ;; never); ssccli reported NEAR and FAR at once.  Lines:
       ;; "Proximity sensor measurement: NEAR" (or FAR).  Each change is
       ;; logged, to compare with what the author sees.
       (setvbuf (current-output-port) 'line)
       (let restart ()
         (let ((port (open-pipe* OPEN_READ
                                 #$(file-append libssc "/bin/ssccli")
                                 "--sensor" "proximity" "--timeout" "864000"))
               (near #f))
           (let loop ()
             (let ((line (read-line port)))
               (unless (eof-object? line)
                 (reap!)
                 (cond ((and (string-contains line "NEAR") (not near))
                        (set! near #t)
                        (display "near\n")
                        (set-near! #t))
                       ((and (string-contains line "FAR") near)
                        (set! near #f)
                        (display "far\n")
                        (set-near! #f)))
                 (loop))))
           (close-pipe port)
           (set-near! #f)
           (display "ssccli ended; again in 5 s\n")
           (sleep 5)
           (restart))))))

(define (pro1x-shake-torch-program action)
  ;; Two shakes toggle the torch (author, 2026-10-31): reads the
  ;; accelerometer from the SSC (ssccli, a second client next to
  ;; iio-sensor-proxy), "Accelerometer sensor measurement: X=… Y=… Z=…
  ;; m/s²".  What marks a shake is a quick change of direction (author):
  ;; NEEDED reversals of the motion (the sample minus a slow gravity
  ;; average, beyond THRESHOLD) within WINDOW toggle white:flash-0, in any
  ;; orientation; a single out-and-back flick gives about two, a double
  ;; shake three or more, and jitter only adds reversals.  Not in a
  ;; pocket (/run/pro1x-pocket); 1.5 s quiet after a toggle.  The torch
  ;; guard turns it off after its timeout.  Every reversal is logged.
  ;; State: 2026-10-31: the first detector (bursts of total force, upright
  ;; test) missed fast and slow pairs on the phone; this one calibrated on
  ;; the author's recorded shakes (12-35 readings a second): 2-3
  ;; reversals per double shake.  Threshold 5 -> 8 -> 11 m/s²: too
  ;; sensitive, then still too permissive (author).  The recorded double
  ;; shakes had reversals of 5.5-31 m/s²: at 11 they need to be firmer.
  ;; 2026-11-06: still too easy (author): 15 m/s², within 1.0 s (1.2).
  ;; 2026-12-05: the SSC batches the samples and sends them every 250 ms
  ;; (libssc/batching), so the phone wakes 4 times a second for them, not
  ;; 13.  Times are counted in samples at the sensor's 13 Hz, since a batch
  ;; arrives all at once.
  (program-file
   "pro1x-shake-torch"
   #~(begin
       (use-modules (ice-9 popen) (ice-9 rdelim) (ice-9 regex) (ice-9 format)
                    (ice-9 ftw) (srfi srfi-1))
       (define threshold 15.0)          ;m/s² of motion (gravity removed)
       (define needed 3)                ;reversals …
       (define window 1.0)              ;… within this many seconds
       (define rate 13.0)               ;samples a second (the SSC's lowest)
       (define batch-us 250000)         ;the SSC sends samples this often
       (define torch "/sys/class/leds/white:flash-0")
       ;; Seconds of samples received, for the shake timing: the batches
       ;; come all at once, so their arrival time says little.
       (define samples 0)
       (define (now) (/ samples rate))
       (define (read-number file)
         (or (false-if-exception
              (string->number (call-with-input-file file read-line)))
             0))
       ;; A command: run in each Sway session, through pro1x-open.
       (define swaymsg #$(file-append swayfx "/bin/swaymsg"))
       (define (sway-exec! command)
         (for-each
          (lambda (uid)
            (for-each (lambda (f)
                        (system* swaymsg "-s"
                                 (string-append "/run/user/" uid "/" f)
                                 (string-append "exec pro1x-open " command)))
                      (or (scandir (string-append "/run/user/" uid)
                                   (lambda (f) (string-prefix? "sway-ipc." f)))
                          '())))
          (or (scandir "/run/user" string->number) '())))
       (define (toggle!)
         (if (string? #$action)
             (begin (sway-exec! #$action)
                    (format #t "shake: ~a~%" #$action))
             (torch!)))
       (define (torch!)
         (let ((on? (> (read-number (string-append torch "/brightness")) 0)))
           (call-with-output-file (string-append torch "/brightness")
             (lambda (port)
               (display (if on? 0 (read-number
                                   (string-append torch "/max_brightness")))
                        port)))
           (format #t "shake: torch ~a~%" (if on? "off" "on"))))
       (define rx (make-regexp "X=([-0-9.]+) Y=([-0-9.]+) Z=([-0-9.]+)"))
       ;; Gravity: a slow average of every sample (about 0.5 s at the
       ;; sensor's rate), which follows the hand.  The motion is the sample
       ;; minus gravity; a reversal is a strong motion pointing against the
       ;; previous strong one.  REVERSALS: their times, newest first.
       (define g #f) (define last-motion #f)
       (define reversals '()) (define quiet-until 0.0)
       (define (sample! x y z)
         (set! samples (+ samples 1))
         (let ((t (now)) (a (list x y z)))
           (unless g (set! g a))
           (let* ((m (map - a g))
                  (n (sqrt (apply + (map * m m)))))
             (set! g (map (lambda (gi ai) (+ (* 0.93 gi) (* 0.07 ai))) g a))
             (when (> n threshold)
               (when (and last-motion (< (apply + (map * m last-motion)) 0))
                 (set! reversals
                       (cons t (filter (lambda (r) (< (- t r) window))
                                       reversals)))
                 (format #t "reversal ~a, ~,1f m/s²~%" (length reversals) n)
                 (when (and (>= (length reversals) needed)
                            (>= t quiet-until)
                            (not (file-exists? "/run/pro1x-pocket")))
                   (set! reversals '())
                   (set! quiet-until (+ t 1.5))
                   (toggle!)))
               (set! last-motion m)))))
       (setvbuf (current-output-port) 'line)
       ;; In a pocket the sensor rests (it costs about 4 % of a core,
       ;; measured 2026-11-01): one stream, ended (by its PID, which the
       ;; shell prints before exec) when the proximity sensor reads near,
       ;; started again when away.  Not a stream every 20 s: the ADSP
       ;; crashed after some 45 of those (2026-10-31 23:50), and it had
       ;; crashed once without this service too.
       (define (pocketed?) (file-exists? "/run/pro1x-pocket"))
       (let loop ((resting? #f))
         (if (pocketed?)
             (begin
               (unless resting? (format #t "pocket: sensor resting~%"))
               (sleep 1)
               (loop #t))
         (let* ((port (open-pipe* OPEN_READ "/bin/sh" "-c"
                                  (string-append
                                   "echo $$; LIBSSC_BATCH_PERIOD_US="
                                   (number->string batch-us) " exec "
                                   #$(file-append libssc/batching
                                                  "/bin/ssccli")
                                   " --sensor accelerometer --timeout 864000")))
                (pid (string->number (read-line port))))
           (let read-loop ((n 0))
             (let ((line (read-line port)))
               (cond
                ((eof-object? line)
                 (when pid                       ;not ended by us
                   (format #t "ssccli ended after ~a samples~%" n)))
                ((and pid (pocketed?))
                 (false-if-exception (kill pid SIGTERM))
                 (set! pid #f)
                 (read-loop n))
                ((regexp-exec rx line)
                 => (lambda (m)
                      (sample! (string->number (match:substring m 1))
                               (string->number (match:substring m 2))
                               (string->number (match:substring m 3)))
                      (read-loop (+ n 1))))
                (else (format #t "ssccli: ~a~%" line) (read-loop n)))))
           (close-pipe port)
           ;; Ended by itself (the ADSP gone?): wait before trying again.
           (when pid (sleep 30))
           (loop #f)))))))

(define (pro1x-shake-torch-shepherd-service config)
  (if (pro1x-hardware-shake-torch? config)
      (list
       (shepherd-service
        (provision '(pro1x-shake-torch))
        (requirement '(iio-sensor-proxy))
        (documentation "Toggle the torch (or run shake-action) with two shakes.")
        (start #~(make-forkexec-constructor
                  (list #$(pro1x-shake-torch-program
                           (let ((a (pro1x-hardware-shake-action config)))
                             (if (string? a) a #f))))
                  #:log-file "/var/log/pro1x-shake-torch.log"))
        (stop #~(make-kill-destructor))
        (respawn? #t)))
      '()))

(define (pro1x-cpu-mode-shepherd-service config)
  ;; The CPU mode (pro1x-cpu-mode watch): the one chosen in quick actions,
  ;; else cpu-mode, applied at boot, and auto followed while chosen.
  (list
   (shepherd-service
    (provision '(pro1x-cpu-mode))
    (documentation "Set the CPU's energy mode (auto, battery, balanced, performance).")
    (start #~(make-forkexec-constructor
              (list #$(file-append pro1x-sway-config "/bin/pro1x-cpu-mode")
                    "watch"
                    #$(symbol->string (pro1x-hardware-cpu-mode config)))
              #:log-file "/var/log/pro1x-cpu-mode.log"))
    (stop #~(make-kill-destructor))
    (respawn? #t))))

(define (pro1x-neard-shepherd-service config)
  ;; neard for the NFC wallet (pro1x-nfc), from boot (author, 2026-11-23:
  ;; it said "neard is not running").  It finds the adapter whenever
  ;; nxp-nci binds; with no NFC device it waits.
  (list
   (shepherd-service
    (provision '(neard))
    (requirement '(dbus-system))
    (documentation "Run neard, the NFC daemon.")
    (start #~(make-forkexec-constructor
              (list #$(file-append neard "/libexec/nfc/neard") "-n")
              #:log-file "/var/log/neard.log"))
    (stop #~(make-kill-destructor))
    (respawn? #t))))

(define (pro1x-pocket-shepherd-service config)
  (if (pro1x-hardware-double-tap-wake? config)
      (list
       (shepherd-service
        (provision '(pro1x-pocket))
        (requirement '(iio-sensor-proxy))
        (documentation "Note when the proximity sensor sees something near.")
        (start #~(make-forkexec-constructor
                  (list #$pro1x-pocket-program)
                  #:log-file "/var/log/pro1x-pocket.log"))
        (stop #~(make-kill-destructor))
        (respawn? #t)))
      '()))

(define (pro1x-torch-guard-program timeout)
  (program-file
   "pro1x-torch-guard"
   #~(begin
       (use-modules (ice-9 ftw) (ice-9 rdelim) (srfi srfi-1))
       ;; The phone's flash LEDs: white:flash-0, amber:flash-1.
       (define (flash-leds)
         (map (lambda (f) (string-append "/sys/class/leds/" f))
              (or (scandir "/sys/class/leds"
                           (lambda (f) (string-contains f ":flash")))
                  '())))
       (define (on? led)
         (let ((v (false-if-exception
                   (call-with-input-file (string-append led "/brightness")
                     read-line))))
           (and v (not (equal? v "0")))))
       (define (off! led)
         (call-with-output-file (string-append led "/brightness")
           (lambda (port) (display "0" port)))
         (format #t "~a on for ~as: switched off~%" led #$timeout)
         (force-output))
       ;; SINCE: alist of LED -> time it was first seen on.
       (let loop ((since '()))
         (sleep 2)
         (let* ((now (current-time))
                (since (filter-map
                        (lambda (led)
                          (and (on? led)
                               (cons led (or (assoc-ref since led) now))))
                        (flash-leds))))
           (for-each (lambda (entry)
                       (when (>= (- now (cdr entry)) #$timeout)
                         (off! (car entry))))
                     since)
           (loop (remove (lambda (entry)
                           (>= (- now (cdr entry)) #$timeout))
                         since)))))))

(define (pro1x-torch-guard-shepherd-service config)
  (let ((timeout (pro1x-hardware-torch-timeout config)))
    (if timeout
        (list
         (shepherd-service
          (provision '(pro1x-torch-guard))
          (requirement '(file-systems))
          (documentation "Switch the torch off after it has been on a while.")
          (start #~(make-forkexec-constructor
                    (list #$(pro1x-torch-guard-program timeout))
                    #:log-file "/var/log/pro1x-torch-guard.log"))
          (stop #~(make-kill-destructor))
          (respawn? #t)))
        '())))

(define* (pro1x-charge-limit-program limit resume #:optional (awake? #t))
  (program-file
   "pro1x-charge-limit"
   #~(begin
       (use-modules (ice-9 popen) (ice-9 rdelim))
       ;; The charger's switch: our patch's module parameter (7.1, Y/N) or
       ;; the driver's charging_enabled attribute (moWerk's 7.3 series,
       ;; 1/0); both take 1 and 0.
       (define param
         (if (file-exists? "/sys/module/pro1x_charger_icl/parameters/charge_enable")
             "/sys/module/pro1x_charger_icl/parameters/charge_enable"
             "/sys/class/power_supply/usb/device/charging_enabled"))
       (define capacity "/sys/class/power_supply/battery/capacity")
       (define (read-file file)
         (false-if-exception (call-with-input-file file read-line)))
       ;; Charger feedback: the usb supply's online file, looked at on each
       ;; power_supply uevent between the limit's passes (the charger
       ;; driver sends one about 1.5 s after a plug, measured).  A charger
       ;; plugged in buzzes once if it charges, twice if the limit holds
       ;; charging off.
       (define (plugged?)
         (equal? (read-file "/sys/class/power_supply/usb/online") "1"))
       (define was-plugged? (plugged?))
       (define (charger-feedback)
         ;; Let the battery's status settle: its driver looks again 2 s
         ;; after a plug.
         (usleep 2000000)
         (let ((enabled? (or (not (file-exists? param))
                             (member (read-file param) '("Y" "1"))))
               (status (read-file "/sys/class/power_supply/battery/status")))
           (format #t "~a%: charger plugged, ~a~%" (read-file capacity)
                   (if enabled? status "held off by the limit"))
           (force-output)
           (cond ((not enabled?)
                  (system* #$(file-append pro1x-vibrate "/bin/pro1x-vibrate")
                           "60" "140" "60"))
                 ((member status '("Charging" "Full"))
                  (system* #$(file-append pro1x-vibrate "/bin/pro1x-vibrate")
                           "120")))))
       (define events
         (open-pipe* OPEN_READ #$(file-append eudev "/bin/udevadm")
                     "monitor" "--kernel" "--subsystem-match=power_supply"))
       ;; Wait SECONDS, or less: #t as soon as a charger is plugged in, for
       ;; the limit's pass to run before the feedback.
       (define (watch-charger seconds)
         (let ((end (+ (current-time) seconds)))
           (let wait ()
             (let ((left (- end (current-time))))
               (and (> left 0)
                    (begin
                      (when (pair? (car (select (list events) '() '() left)))
                        (let drain ()
                          (if (eof-object? (read-line events))
                              (error "udevadm monitor ended")
                              (when (char-ready? events) (drain)))))
                      (let* ((now? (plugged?))
                             (new? (and now? (not was-plugged?))))
                        (set! was-plugged? now?)
                        (or new? (wait)))))))))
       (define plugged-now? #f)
       (define (set-charging! on?)
         (call-with-output-file param
           (lambda (port) (display (if on? "1" "0") port)))
         (format #t "~a%: charging ~a~%" (read-file capacity)
                 (if on? "allowed" "held off"))
         (force-output))
       ;; config.scm's charging-awake?, where the kernel has the switch
       ;; (pro1x-charger-awake-switch on moWerk's 7.3 charger patches).
       (let ((switch "/sys/module/pro1x_charger_icl/parameters/awake_charging"))
         (when (file-exists? switch)
           (false-if-exception
            (call-with-output-file switch
              (lambda (port) (display #$(if awake? "Y" "N") port))))))
       (if (not (file-exists? param))
           (begin
             (format #t "~a missing: this kernel has no charge control~%"
                     param)
             (force-output)
             ;; Stay up (no respawn loop) and do nothing.
             (let idle ()
               (when (watch-charger 3600) (charger-feedback))
               (idle)))
           ;; config.scm's limits, unless quick actions override them until
           ;; reboot (pro1x-charge-limit: "LIMIT RESUME" or "off" in
           ;; /run/pro1x-charge-limit).  Read on each pass: an override
           ;; applies at once (author, 2026-11-01).
           (let loop ()
             (let* ((chosen (read-file "/run/pro1x-charge-limit"))
                    (fields (if chosen (string-split chosen #\space) '()))
                    (limit (if chosen
                               (and (= 2 (length fields))
                                    (string->number (car fields)))
                               #$limit))
                    (resume (if (and chosen limit)
                                (string->number (cadr fields))
                                #$resume))
                    (pct (string->number (or (read-file capacity) "")))
                    (on? (member (read-file param) '("Y" "1"))))
               (cond ((not pct) #t)
                     ((not limit)               ;off: charge to full
                      (unless on? (set-charging! #t)))
                     ((and on? (>= pct limit)) (set-charging! #f))
                     ((and (not on?) (<= pct resume)) (set-charging! #t))))
             (when plugged-now? (charger-feedback))
             (set! plugged-now? (watch-charger 60))
             (loop))))))

(define (pro1x-charge-limit-shepherd-service config)
  ;; Always there: a quick actions override applies even when config.scm
  ;; sets no limit.
  (let ((limit (pro1x-hardware-charge-limit config)))
    (list
         (shepherd-service
          (provision '(pro1x-charge-limit))
          (requirement '(file-systems))
          (documentation "Stop charging at the charge limit, resume below it.")
          (start #~(make-forkexec-constructor
                    (list #$(pro1x-charge-limit-program
                             limit (and limit
                                        (pro1x-hardware-charge-resume config))
                             (pro1x-hardware-charging-awake? config)))
                    #:log-file "/var/log/pro1x-charge-limit.log"))
          ;; Stopping the service lets the battery charge to full again.
          (stop #~(lambda (running . args)
                    (apply (make-kill-destructor) running args)
                    (for-each
                     (lambda (switch)
                       (false-if-exception
                        (call-with-output-file switch
                          (lambda (port) (display "1" port)))))
                     '("/sys/module/pro1x_charger_icl/parameters/charge_enable"
                       "/sys/class/power_supply/usb/device/charging_enabled"))
                    #f))
          (respawn? #t)))))

(define pro1x-swap-script
  (program-file "pro1x-swap"
    #~(begin
        (setenv "PATH"
                (string-append #$coreutils "/bin:" #$util-linux "/bin:"
                               #$util-linux "/sbin:" #$btrfs-progs "/bin:"
                               #$e2fsprogs "/sbin:" #$gawk "/bin:"
                               #$sed "/bin:" #$grep "/bin:"
                               ;; herd, to rewrite the boot menu.
                               "/run/current-system/profile/bin"))
        (apply execl #$(file-append bash-minimal "/bin/sh") "sh"
               #$(local-file (repository-file "device/boot/pro1x-swap"))
               (cdr (command-line))))))

(define (pro1x-swap-shepherd-service config)
  (let ((size (pro1x-hardware-swap-size config)))
    (if size
        (list
         (shepherd-service
          (provision '(pro1x-swap))
          (requirement '(file-systems))
          (documentation "The swap file (swap-size), and the resume arguments
of hibernation for the boot menu.")
          (start #~(lambda _
                     (zero? (system* #$pro1x-swap-script "start" #$size))))
          (stop #~(lambda _
                    (system* #$pro1x-swap-script "stop")
                    #f))))
        '())))

(define (pro1x-clock-shepherd-service config)
  (list
   (shepherd-service
    (provision '(pro1x-clock))
    (requirement '(file-systems))
    (documentation "Set the clock at boot from the last saved time and the
RTC; save them every 10 minutes and at shutdown")
    (start #~(lambda args
               (system* "/bin/sh" #$pro1x-clock-script "restore")
               (apply (make-forkexec-constructor
                       (list "/bin/sh" #$pro1x-clock-script "run")
                       #:log-file "/var/log/pro1x-clock.log")
                      args)))
    (stop #~(lambda (running . args)
              (apply (make-kill-destructor) running args)
              (system* "/bin/sh" #$pro1x-clock-script "save")
              #f)))))

(define (pro1x-hardware-account-groups config)
  (list (user-group (name "feedbackd") (system? #t))))

;; feedbackd's own rule for status LEDs (its data/90-feedbackd.rules),
;; which Guix's package does not install, with store paths: the RGB
;; notification LED (rgb:status) is tagged for feedbackd, gets the pattern
;; trigger (ledtrig-pattern, CONFIG_LEDS_TRIGGER_PATTERN) and its
;; attributes are given to group feedbackd by fbd-ledctrl.
(define pro1x-feedbackd-led-rules
  (mixed-text-file
   "90-pro1x-feedbackd-led.rules"
   "SUBSYSTEM==\"leds\", DEVPATH==\"*/*:status\", ENV{FEEDBACKD_TYPE}=\"led\", "
   "RUN{builtin}+=\"kmod load ledtrig-pattern\", RUN+=\""
   feedbackd-0.8 "/libexec/fbd-ledctrl -p %S%p -t pattern -G feedbackd\"\n"))

(define %pro1x-keyboard-languages
  ;; Language, Guix's dictionary and its file name, and the name stevia looks
  ;; for (lang_REGION).
  `(("en" ,hunspell-dict-en-us "en_US" "en_US")
    ("fr" ,hunspell-dict-fr-classique "fr-classique" "fr_FR")
    ("de" ,hunspell-dict-de "de_DE" "de_DE")
    ("it" ,hunspell-dict-it-it "it_IT" "it_IT")))

(define (pro1x-keyboard-language-entries config)
  (map (lambda (language)
         (or (assoc language %pro1x-keyboard-languages)
             (error "keyboard-languages: no dictionary for" language)))
       (cons "en" (delete "en" (pro1x-hardware-keyboard-languages config)))))

(define (pro1x-keyboard-dictionaries config)
  ;; share/hunspell in the system profile, under the names stevia looks for.
  (package
    (name "pro1x-keyboard-dictionaries")
    (version "0.1")
    (source #f)
    (build-system trivial-build-system)
    (arguments
     (list
      #:modules '((guix build utils))
      #:builder
      #~(begin
          (use-modules (guix build utils))
          (let ((dir (string-append #$output "/share/hunspell")))
            (mkdir-p dir)
            (for-each
             (lambda (entry)
               (for-each
                (lambda (ext)
                  (symlink (string-append (car entry) "/share/hunspell/"
                                          (cadr entry) ext)
                           (string-append dir "/" (caddr entry) ext)))
                '(".aff" ".dic")))
             (list #$@(map (lambda (entry)
                             #~(list #$(list-ref entry 1)
                                     #$(list-ref entry 2)
                                     #$(list-ref entry 3)))
                           (pro1x-keyboard-language-entries config))))))))
    (home-page "https://git.sr.ht/~mlaparie/fxtec-pro1x-guix")
    (synopsis "Word completion dictionaries for the on-screen keyboard")
    (description "The Hunspell dictionaries chosen with keyboard-languages,
under the file names stevia looks for.")
    (license license:gpl3+)))

(define (pro1x-hardware-etc config)
  ;; /etc/pro1x/dim.conf, shell variables for pro1x-idle and pro1x-dim, and
  ;; /etc/pro1x/charge.conf.
  (let ((after (pro1x-hardware-dim-after config)))
    `(("pro1x/dim.conf"
       ,(plain-file "dim.conf"
                    (string-append
                     "# Written by pro1x-hardware-service-type (config.scm).\n"
                     "DIM_AFTER=" (if after (number->string after) "") "\n"
                     "DIM_LEVEL="
                     (number->string (pro1x-hardware-dim-level config))
                     "\n"
                     "BLANK_AFTER="
                     (number->string (pro1x-hardware-blank-after config))
                     "\n"
                     "LOCK_AFTER="
                     (let ((lock (pro1x-hardware-lock-after config)))
                       (if lock (number->string lock) ""))
                     "\n"
                     "AUTO_SLEEP="
                     (let ((s (pro1x-hardware-auto-sleep config)))
                       (if s (number->string s) ""))
                     "\n")))
      ;; /etc/pro1x/browser.conf: for pro1x-browser-fit.
      ("pro1x/browser.conf"
       ,(plain-file "browser.conf"
                    (string-append
                     "# Written by pro1x-hardware-service-type (config.scm).\n"
                     "BROWSER_FIT="
                     (if (pro1x-hardware-browser-fit? config) "yes" "no")
                     "\n")))
      ;; /etc/pro1x/keyboard.conf: the on-screen keyboard's layouts and
      ;; dictionaries, for pro1x-osk.
      ("pro1x/keyboard.conf"
       ,(plain-file "keyboard.conf"
                    (string-append
                     "# Written by pro1x-hardware-service-type (config.scm).\n"
                     "KEYBOARD_LAYOUTS=\""
                     (string-join (pro1x-hardware-keyboard-layouts config))
                     "\"\nKEYBOARD_DICTIONARIES=\""
                     (string-join (map cadddr (pro1x-keyboard-language-entries config)))
                     "\"\n")))
      ;; /etc/pro1x/lock.conf: the lock screen keyboard's colours, for
      ;; pro1x-lock.
      ("pro1x/lock.conf"
       ,(plain-file "lock.conf"
                    (string-append
                     "# Written by pro1x-hardware-service-type (config.scm).\n"
                     "KEYBOARD="
                     (symbol->string (pro1x-hardware-lock-keyboard config))
                     "\n")))
      ;; /etc/pro1x/apps.conf: the app lists and the camera button's
      ;; triple press, for pro1x-portrait-apps, pro1x-open,
      ;; pro1x-camera-button and pro1x-call-watch.
      ("pro1x/apps.conf"
       ,(plain-file "apps.conf"
                    (string-append
                     "# Written by pro1x-hardware-service-type (config.scm).\n"
                     "PORTRAIT_APPS='"
                     (string-join (pro1x-hardware-portrait-apps config)) "'\n"
                     "LANDSCAPE_APPS='"
                     (string-join (pro1x-hardware-landscape-apps config)) "'\n"
                     "SENSOR_APPS='"
                     (string-join (pro1x-hardware-sensor-apps config)) "'\n"
                     "FULLSCREEN_APPS='"
                     (string-join (pro1x-hardware-fullscreen-apps config)) "'\n"
                     "LOCK_SCREEN_APPS='"
                     (string-join (pro1x-hardware-lock-screen-apps config)) "'\n"
                     "CAMERA_TRIPLE_PRESS='"
                     (pro1x-hardware-camera-triple-press config) "'\n")))
      ;; /etc/sway/pro1x.d/apps.conf: fullscreen-apps as Sway rules (the
      ;; Sway config includes the directory).
      ("sway/pro1x.d/apps.conf"
       ,(plain-file "apps.conf"
                    (string-append
                     "# Written by pro1x-hardware-service-type (config.scm):\n"
                     "# fullscreen-apps.\n"
                     (string-concatenate
                      (map (lambda (app)
                             (string-append "for_window [app_id=\"^"
                                            (regexp-quote app)
                                            "$\"] fullscreen enable\n"))
                           (pro1x-hardware-fullscreen-apps config))))))
      ;; /etc/pro1x/sleep.conf: what may wake the phone, for pro1x-sleep.
      ("pro1x/sleep.conf"
       ,(plain-file "sleep.conf"
                    (string-append
                     "# Written by pro1x-hardware-service-type (config.scm).\n"
                     "WAKE_ON='"
                     (string-join (map symbol->string
                                       (pro1x-hardware-wake-on config)))
                     "'\n"
                     (let ((led (pro1x-hardware-sleep-led config)))
                       (string-append
                        "SLEEP_LED='" (if led (led-intensity (car led)) "")
                        "'\nSLEEP_LEVEL="
                        (if led (number->string (cadr led)) "0") "\n")))))
      ;; /etc/pro1x/bt.conf: Bluetooth auto-off delay, for pro1x-bt-auto-off
      ;; (quick actions overrides it until reboot).
      ("pro1x/bt.conf"
       ,(plain-file "bt.conf"
                    (string-append
                     "# Written by pro1x-hardware-service-type (config.scm).\n"
                     "BT_AUTO_OFF="
                     (let ((d (pro1x-hardware-bt-auto-off config)))
                       (if d (number->string d) ""))
                     "\n")))
      ;; /etc/pro1x/cpu.conf: the CPU mode for good, for pro1x-cpu-mode
      ;; (quick actions override it until reboot).
      ("pro1x/cpu.conf"
       ,(plain-file "cpu.conf"
                    (string-append
                     "# Written by pro1x-hardware-service-type (config.scm).\n"
                     "CPU_MODE="
                     (symbol->string (pro1x-hardware-cpu-mode config)) "\n")))
      ;; /etc/pro1x/led.conf: the unlocked indicator, for pro1x-blank-led.
      ("pro1x/led.conf"
       ,(plain-file "led.conf"
                    (let ((led (pro1x-hardware-unlocked-led config)))
                      (string-append
                       "# Written by pro1x-hardware-service-type (config.scm).\n"
                       "UNLOCKED_LED='"
                       (if led (led-intensity (car led)) "") "'\n"
                       "UNLOCKED_LEVEL="
                       (if led (number->string (cadr led)) "0") "\n"))))
      ;; /etc/pro1x/charge.conf: the charge limit, for sway-quick-actions
      ;; to show (the service itself gets the values directly).
      ("pro1x/charge.conf"
       ,(plain-file "charge.conf"
                    (let ((limit (pro1x-hardware-charge-limit config)))
                      (string-append
                       "# Written by pro1x-hardware-service-type (config.scm).\n"
                       "CHARGE_LIMIT=" (if limit (number->string limit) "") "\n"
                       "CHARGE_RESUME="
                       (if limit
                           (number->string (pro1x-hardware-charge-resume config))
                           "")
                       "\n")))))))

(define (pro1x-idle-gsettings config)
  ;; Phosh's blank and lock delays as system-wide GSettings defaults: an
  ;; override in the system profile, compiled by Guix's glib-schemas hook.
  (let ((blank (pro1x-hardware-blank-after config))
        (lock (pro1x-hardware-lock-after config)))
    (package
      (name "pro1x-idle-gsettings")
      (version "0.1")
      (source #f)
      (build-system trivial-build-system)
      (arguments
       (list
        #:modules '((guix build utils))
        #:builder
        #~(begin
            (use-modules (guix build utils))
            (let ((dir (string-append #$output "/share/glib-2.0/schemas")))
              (mkdir-p dir)
              (call-with-output-file
                  (string-append dir "/92_pro1x-idle.gschema.override")
                (lambda (port)
                  ;; Twice: Phosh's own override sets idle-delay=60 for
                  ;; the Phosh desktop ([...:Phosh], when XDG_CURRENT_DESKTOP
                  ;; has Phosh), which beat the plain section there: the
                  ;; Phosh session kept blanking after 60 s (2026-10-30).
                  (for-each
                   (lambda (suffix)
                     (format port "[org.gnome.desktop.session~a]~%idle-delay=uint32 ~a~%~%[org.gnome.desktop.screensaver~a]~%lock-enabled=~a~%lock-delay=uint32 ~a~%~%"
                             suffix #$blank suffix
                             #$(if lock "true" "false") #$(or lock 0)))
                   '("" ":Phosh"))))))))
      (home-page "https://git.sr.ht/~mlaparie/fxtec-pro1x-guix")
      (synopsis "Pro1X blank and lock delays")
      (description "GSettings defaults for the blank and lock delays.")
      (license license:gpl3+))))

(define pro1x-hardware-service-type
  (service-type
   (name 'pro1x-hardware)
   (extensions
    (list
     ;; udev rules: dma-buf, haptics, slider symlink, optional touch matrix
     ;; udev only reads lib/udev/rules.d/ inside each item: a bare rules
     ;; file is silently ignored, hence file->udev-rule.
     (service-extension udev-service-type
                        (lambda (config)
                          (list (file->udev-rule "60-pro1x.rules"
                                                 (pro1x-udev-rules config))
                                (file->udev-rule
                                 "90-pro1x-feedbackd-led.rules"
                                 pro1x-feedbackd-led-rules))))
     ;; /etc/pro1x/dim.conf, /etc/pro1x/charge.conf
     (service-extension etc-service-type pro1x-hardware-etc)
     ;; Phosh's blank and lock delays; notification LED colours; nfctool
     (service-extension profile-service-type
                        (lambda (config)
                          (cons* (pro1x-idle-gsettings config)
                                 (pro1x-keyboard-dictionaries config)
                                 neard
                                 (pro1x-feedbackd-theme config))))
     ;; neard's D-Bus policy (org.neard)
     (service-extension dbus-root-service-type (const (list neard)))
     ;; feedbackd group (vibration motor)
     (service-extension account-service-type
                        pro1x-hardware-account-groups)
     ;; clock from the RTC (pro1x-clock)
     (service-extension shepherd-root-service-type
                        (lambda (config)
                          (append (pro1x-clock-shepherd-service config)
                                  (pro1x-neard-shepherd-service config)
                                  (pro1x-swap-shepherd-service config)
                                  (pro1x-doubletap-shepherd-service config)
                                  (pro1x-pocket-shepherd-service config)
                                  (pro1x-shake-torch-shepherd-service config)
                                  (pro1x-cpu-mode-shepherd-service config)
                                  (pro1x-charge-limit-shepherd-service
                                   config)
                                  (pro1x-torch-guard-shepherd-service
                                   config)
                                  (pro1x-charge-led-shepherd-service
                                   config))))))
   (default-value (pro1x-hardware-configuration))
   (description "Core hardware support for the F(x)tec Pro1X: udev rules for
cameras, haptics, GPIO slider, and optional touch calibration for display gaps.")))
