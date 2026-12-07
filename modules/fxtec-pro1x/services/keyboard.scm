;;; fxtec-pro1x/services/keyboard.scm — keyd + XKB layout + dconf persistence
;;; + keyboard backlight
;;;
;;; pro1x-kbd-backlight lights the keyboard (LED white:kbd_backlight, on/off)
;;; while the keyboard is slid out (SW_KEYPAD_SLIDE = 1 on the gpio-keys
;;; device) and the panel is on (DRM connector dpms, which follows sway's
;;; and phoc's output power).  dpms is a cached kernel value; reading it does
;;; not touch the DSI link, unlike backlight actual_brightness.  The LED is
;;; written only when that result changes, so a manual change
;;; (brightnessctl -d white:kbd_backlight set 0) holds until the next slide
;;; or panel change.  Sliding the keyboard out with the panel off turns
;;; the panel on in every running sway (swaymsg on its IPC socket); sway's
;;; bindswitch knows only lid and tablet switches.  Not done for Phosh yet.
;;;
;;; It also turns off after BACKLIGHT-TIMEOUT seconds without a key press
;;; (default 60, #f for never), and on again at the next key, slide-out or
;;; panel-on.  Key presses are read from keyd's virtual keyboard: keyd grabs
;;; the real one.  In config.scm:
;;;   (modify-services (operating-system-user-services base)
;;;     (pro1x-keyboard-service-type
;;;      config => (pro1x-keyboard-configuration
;;;                 (inherit config) (backlight-timeout 120))))
;;;
;;; The hardware keyboard's layout (xkb-layout, xkb-variant, xkb-options)
;;; goes to Sway (/etc/sway/config.d/pro1x-keyboard.conf), to Phosh (the
;;; dconf default of org.gnome.desktop.input-sources, which phoc reads; a
;;; user's own value, as quick actions' layout line writes, wins) and to
;;; /etc/pro1x/hardware-keyboard.conf for quick actions' keymap help.  Not
;;; to the text console: tuigreet's password would get dead keys.
;;; cedilla? installs /etc/pro1x/XCompose (' then c types ç), which the
;;; session start links as ~/.XCompose (%pro1x-xcompose-link).
;;;
;;; State: slide in/out and the power key follow the LED (2026-10-28,
;;; generation 4); panel wake on slide-out not tested yet; the timeout is
;;; build-tested only (2026-10-30).  Layout options and cedilla?:
;;; generation 376 (2026-12-07) has the generated Sway file, the dconf
;;; defaults and /etc/pro1x/XCompose; typing after a new login not tested.

(define-module (fxtec-pro1x services keyboard)
  #:use-module (fxtec-pro1x files)
  #:use-module (gnu packages gnome)         ; dconf
  #:use-module (gnu packages linux)         ; keyd, evtest
  #:use-module (gnu packages wm)            ; sway (swaymsg)
  #:use-module (gnu services)
  #:use-module (gnu services base)
  #:use-module (gnu services configuration)
  #:use-module (gnu services shepherd)
  #:use-module (guix gexp)
  #:use-module (guix records)
  #:export (pro1x-keyboard-configuration
            pro1x-keyboard-configuration?
            make-pro1x-keyboard-configuration
            pro1x-keyboard-service-type
            %pro1x-xcompose-link))

(define-record-type* <pro1x-keyboard-configuration>
  pro1x-keyboard-configuration make-pro1x-keyboard-configuration
  pro1x-keyboard-configuration?
  ;; The hardware keyboard's XKB layout, variant and options, for Sway,
  ;; Phosh and the keymap help in quick actions.
  (xkb-layout  pro1x-keyboard-xkb-layout  (default "us"))
  (xkb-variant pro1x-keyboard-xkb-variant (default "intl"))
  (xkb-options pro1x-keyboard-xkb-options (default "compose:caps"))
  ;; ' then c types ç instead of ć (dead keys of us intl and the like,
  ;; and Compose ' c), through the compose file /etc/pro1x/XCompose.
  (cedilla?    pro1x-keyboard-cedilla?    (default #f))
  ;; Seconds without a key press before the keyboard light goes off; #f:
  ;; never (the light then follows only the slider and the panel).
  (backlight-timeout pro1x-keyboard-backlight-timeout (default 60)))

;;; /etc/keyd/default.conf
(define (pro1x-keyboard-etc config)
  (let* ((layout  (pro1x-keyboard-xkb-layout  config))
         (variant (pro1x-keyboard-xkb-variant config))
         (options (pro1x-keyboard-xkb-options config))
         (cedilla? (pro1x-keyboard-cedilla? config))
         ;; dconf xkb source: "us+intl" when variant present, else just "us"
         (xkb-source (if (string-null? variant)
                         layout
                         (string-append layout "+" variant))))
    (cons*
     `("keyd/default.conf"
       ,(local-file (repository-file "device/input/keyd.conf") "keyd.conf"))
     ;; The hardware keyboard's layout in Sway (Sxmo too), the same for
     ;; every keyboard but the stream's (pro1x.conf).
     `("sway/config.d/pro1x-keyboard.conf"
       ,(plain-file "pro1x-keyboard.conf"
                    (string-append
                     "# From config.scm (pro1x-keyboard-configuration).\n"
                     "input type:keyboard {\n"
                     "    xkb_layout " layout "\n"
                     "    xkb_variant \"" variant "\"\n"
                     "    xkb_options \"" options "\"\n"
                     "}\n")))
     ;; The same for scripts: quick actions' keymap help reads it.
     `("pro1x/hardware-keyboard.conf"
       ,(plain-file "hardware-keyboard.conf"
                    (string-append
                     "# From config.scm (pro1x-keyboard-configuration).\n"
                     "XKB_LAYOUT='" layout "'\n"
                     "XKB_VARIANT='" variant "'\n"
                     "XKB_OPTIONS='" options "'\n"
                     "CEDILLA=" (if cedilla? "yes" "no") "\n")))
     ;; dconf system-db that persists the XKB layout across reboots.
     `("dconf/profile/user"
       ,(plain-file "dconf-profile-user"
                    "user-db:user\nsystem-db:local\n"))
     ;; Compiled here: /etc/dconf is a read-only store link, so
     ;; `dconf update' at activation cannot write /etc/dconf/db/local.
     `("dconf/db/local"
       ,(pro1x-dconf-db
         "dconf-db-local"
         (plain-file "00-keyboard"
                     (string-append
                      "[org/gnome/desktop/input-sources]\n"
                      "sources=[('xkb', '" xkb-source "')]\n"
                      "xkb-options=@as ["
                      (string-join (map (lambda (o) (string-append "'" o "'"))
                                        (string-tokenize
                                         options (char-set-complement
                                                  (char-set #\,))))
                                   ", ")
                      "]\n"))))
     ;; Only with cedilla?: the session links ~/.XCompose to it
     ;; (%pro1x-xcompose-link).
     (if cedilla?
         `(("pro1x/XCompose"
            ,(local-file (repository-file "device/input/XCompose-cedilla")
                         "XCompose")))
         '()))))

;;; For the session start programs: link ~/.XCompose to the port's compose
;;; file while cedilla? is on, and remove that link once it is off.  GTK 3
;;; and 4 read only ~/.XCompose, not XCOMPOSEFILE; libxkbcommon (foot, Qt)
;;; reads both.  A ~/.XCompose or ~/.config/XCompose of the user's own is
;;; left alone (it can include /etc/pro1x/XCompose).
(define %pro1x-xcompose-link
  #~(let* ((target "/etc/pro1x/XCompose")
           (home (or (getenv "HOME") ""))
           (link (string-append home "/.XCompose"))
           (ours? (equal? (false-if-exception (readlink link)) target)))
      (cond ((and (file-exists? target)
                  (not (false-if-exception (lstat link)))
                  (not (file-exists?
                        (string-append (or (getenv "XDG_CONFIG_HOME")
                                           (string-append home "/.config"))
                                       "/XCompose"))))
             (false-if-exception (symlink target link)))
            ((and ours? (not (file-exists? target)))
             (false-if-exception (delete-file link))))))

;;; Compile the dconf keyfile KEYFILE into a GVariant database, like
;;; dconf-profile->db in (gnu services xorg).
(define (pro1x-dconf-db name keyfile)
  (computed-file
   name
   (with-imported-modules '((guix build utils))
     #~(begin
         (use-modules (guix build utils))
         (mkdir "keyfiles")
         (symlink #$keyfile "keyfiles/00-keyfile")
         (invoke #$(file-append dconf "/bin/dconf") "compile"
                 #$output "keyfiles")))))

;;; Keyboard backlight: on while slid out, the panel is on and a key was
;;; pressed less than TIMEOUT seconds ago.
(define (pro1x-kbd-backlight-program timeout)
  (program-file
   "pro1x-kbd-backlight"
   #~(begin
       (use-modules (ice-9 binary-ports)
                    (ice-9 ftw)
                    (ice-9 match)
                    (ice-9 rdelim)
                    (rnrs bytevectors)
                    (srfi srfi-1))

       (define slider "/dev/input/pro1x-slider")
       (define led "/sys/class/leds/white:kbd_backlight/brightness")
       (define ev-sw 5)
       (define sw-keypad-slide 10)

       ;; `evtest --query' exits with 10 when the switch is set.
       (define (slider-open?)
         (= 10 (status:exit-val
                (system* #$(file-append evtest "/bin/evtest") "--query"
                         slider "EV_SW" "SW_KEYPAD_SLIDE"))))

       ;; THUNK's value, computed again only once SECONDS have passed.  The
       ;; loop below runs at every input event (several per key press), and
       ;; scanning /sys/class/input, /sys/class/drm and /run/user each time
       ;; cost 4.5 % of a core while typing (2026-12-05).
       (define (cached seconds thunk)
         (let ((at #f) (value #f))
           (lambda ()
             (let ((now (current-time)))
               (unless (and at (< (- now at) seconds))
                 (set! value (thunk))
                 (set! at now))
               value))))

       (define (panel-on?)
         (any-dsi-on? (or (scandir "/sys/class/drm"
                                   (lambda (f) (string-contains f "-DSI-")))
                          '())))

       (define (any-dsi-on? connectors)
         (match connectors
           (() #f)
           ((c rest ...)
            (or (string=? "On"
                          (call-with-input-file
                              (string-append "/sys/class/drm/" c "/dpms")
                            read-line))
                (any-dsi-on? rest)))))

       ;; Sway does not see the slide switch: turn its outputs on.
       (define (wake-sway!)
         (for-each
          (lambda (dir)
            (for-each
             (lambda (sock)
               (setenv "SWAYSOCK" (string-append dir "/" sock))
               (system* #$(file-append sway "/bin/swaymsg")
                        "output * power on")
               ;; Touch is off while the panel is dark (pro1x-power-key).
               (system* #$(file-append sway "/bin/swaymsg")
                        "input 1046:9286:Goodix_Capacitive_TouchScreen events enabled"))
             (or (scandir dir (lambda (f) (string-prefix? "sway-ipc." f)))
                 '())))
          (map (lambda (uid) (string-append "/run/user/" uid))
               (or (scandir "/run/user"
                            (lambda (f) (not (string-prefix? "." f))))
                   '()))))

       (define (set-led! value)
         (call-with-output-file led
           (lambda (port) (display value port))))

       (define timeout #$timeout)
       (define ev-key 1)

       ;; keyd's virtual keyboard, where key presses arrive (keyd grabs the
       ;; real keyboard).  #f until keyd has created it.
       ;; Key presses arrive on xremap's output device when xremap runs
       ;; (it grabs keyd's), else on keyd's virtual keyboard (keyd grabs
       ;; the real one).
       (define (device-name event)
         (false-if-exception
          (call-with-input-file
              (string-append "/sys/class/input/" event "/device/name")
            read-line)))
       (define (key-event*)
         (let* ((events (or (scandir "/sys/class/input"
                                     (lambda (f) (string-prefix? "event" f)))
                            '()))
                (named (lambda (ok?)
                         (find (lambda (e)
                                 (let ((name (device-name e)))
                                   (and name (ok? name))))
                               events))))
           (or (named (lambda (name) (string-prefix? "xremap" name)))
               (named (lambda (name)
                        (string=? name "keyd virtual keyboard"))))))
       ;; xremap starting or stopping is noticed within 5 s.
       (define key-event (cached 5 key-event*))
       (define current-event #f)
       (define (open-keyboard)
         (let ((event (key-event)))
           (set! current-event event)
           (and event
                (false-if-exception
                 (let ((port (open-input-file
                              (string-append "/dev/input/" event)
                              #:binary #t)))
                   (setvbuf port 'none)
                   port)))))
       ;; Opened again when xremap starts or stops.
       (define (keyboard-for port)
         (if (and port (equal? (key-event) current-event))
             port
             (begin
               (when port (close-port port))
               (open-keyboard))))

       (define (read-event port)
         ;; struct input_event on aarch64: 16-byte timeval, u16 type,
         ;; u16 code, s32 value.  #f at end of file (device gone).
         (let ((event (get-bytevector-n port 24)))
           (and (bytevector? event) (= 24 (bytevector-length event))
                event)))

       ;; Read at most once a second: the loop's own poll interval.
       (define panel-on?/cached (cached 1 panel-on?))
       (define by-hand-off?/cached
         (cached 1
                 (lambda ()
                   (any (lambda (uid)
                          (file-exists?
                           (string-append "/run/user/" uid
                                          "/pro1x-kbd-light-off")))
                        (or (scandir "/run/user"
                                     (lambda (f) (not (string-prefix? "." f))))
                            '())))))

       (let ((port (open-input-file slider #:binary #t)))
         (setvbuf port 'none)
         ;; ACTIVE: time of the last key press, slide-out or panel-on.
         (let loop ((open? (slider-open?)) (last #f) (keyboard #f)
                    (active (current-time)) (panel? (panel-on?)))
           (let* ((keyboard (keyboard-for keyboard))
                  (panel-now? (panel-on?/cached))
                  (active (if (and panel-now? (not panel?))
                              (current-time)
                              active))
                  (recent? (or (not timeout)
                               (< (- (current-time) active) timeout)))
                  ;; Off by hand (Fn+Space, pro1x-kbd-light): a flag in a
                  ;; user's runtime directory keeps it off.
                  (by-hand-off? (by-hand-off?/cached))
                  (value (if (and open? panel-now? recent? (not by-hand-off?))
                             "1" "0")))
             (unless (equal? value last)
               (set-led! value))
             ;; Poll dpms and the timeout once a second meanwhile.
             (match (select (if keyboard (list port keyboard) (list port))
                            '() '() 1)
               ((ready () ())
                (cond
                 ((and keyboard (memq keyboard ready))
                  (let ((event (read-event keyboard)))
                    (cond
                     ((not event)
                      (close-port keyboard)
                      (loop open? value #f active panel-now?))
                     ((and (= ev-key (bytevector-u16-native-ref event 16))
                           (= 1 (bytevector-s32-native-ref event 20)))
                      (loop open? value keyboard (current-time) panel-now?))
                     (else
                      (loop open? value keyboard active panel-now?)))))
                 ((memq port ready)
                  (let* ((event (get-bytevector-n port 24))
                         (open-now?
                          (if (and (= ev-sw (bytevector-u16-native-ref event 16))
                                   (= sw-keypad-slide
                                      (bytevector-u16-native-ref event 18)))
                              (= 1 (bytevector-s32-native-ref event 20))
                              open?)))
                    (when (and open-now? (not open?) (not panel-now?))
                      (wake-sway!))
                    (loop open-now? value keyboard
                          (if (and open-now? (not open?))
                              (current-time)
                              active)
                          panel-now?)))
                 (else (loop open? value keyboard active panel-now?))))
               (_ (loop open? value keyboard active panel-now?)))))))))

;;; Shepherd services: keyd, keyboard backlight
(define (pro1x-keyboard-shepherd-services config)
  (list
   (shepherd-service
    (provision '(pro1x-kbd-backlight))
    (requirement '(udev keyd))
    (documentation "Keyboard backlight on while slid out, the panel is on
and a key was pressed recently.")
    (start #~(make-forkexec-constructor
              (list #$(pro1x-kbd-backlight-program
                       (pro1x-keyboard-backlight-timeout config)))
              #:log-file "/var/log/pro1x-kbd-backlight.log"))
    (stop #~(make-kill-destructor))
    (respawn? #t))
   (shepherd-service
    (provision '(keyd))
    (requirement '(udev))
    (documentation "keyd — keyboard Fn-layer remapping for the Pro1X")
    (start
     #~(make-forkexec-constructor
        (list #$(file-append keyd "/bin/keyd"))
        #:log-file "/var/log/keyd.log"))
    (stop #~(make-kill-destructor))
    (respawn? #t))))

(define (pro1x-keyboard-packages config)
  (list keyd dconf))

(define pro1x-keyboard-service-type
  (service-type
   (name 'pro1x-keyboard)
   (extensions
    (list
     (service-extension etc-service-type          pro1x-keyboard-etc)
     (service-extension shepherd-root-service-type pro1x-keyboard-shepherd-services)
     (service-extension profile-service-type       pro1x-keyboard-packages)
     ;; A deploy installs a new /etc/keyd/default.conf, but the running
     ;; keyd kept the old map until a reboot (author, 2026-10-30): reload
     ;; it at activation.  At boot keyd is not running yet; that reload
     ;; fails and does nothing.
     (service-extension activation-service-type
                        (const
                         #~(false-if-exception
                            (system* #$(file-append keyd "/bin/keyd")
                                     "reload"))))))
   (default-value (pro1x-keyboard-configuration))
   (description "Hardware keyboard support for the F(x)tec Pro1X: keyd Fn-layer
remapping, XKB layout, dconf system-db so the layout survives reboots, and the
keyboard backlight.")))
