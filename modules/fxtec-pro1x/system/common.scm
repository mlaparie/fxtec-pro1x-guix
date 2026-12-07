;;; fxtec-pro1x/system/common.scm — what the Pro¹x systems share
;;;
;;; Root SSH by key, for guix deploy from a PC (scripts/deploy.sh): the
;;; key pair is made on the PC when the phone is flashed (scripts/flash.sh,
;;; ~/.ssh/pro1x-guix).  A system built with ROOT-SSH-KEYS (public key
;;; files) lets root in with them and puts the first one in new users'
;;; homes as ~/.ssh/pro1x-guix.pub, so the owner's own configuration can
;;; refer to it.
;;;
;;; /etc/guix/config.scm and /etc/guix/channels.scm: starting files for the
;;; phone's owner (channels: see (fxtec-pro1x services channels)).
;;; config.scm inherits the port's system from the channel, so guix pull still
;;; brings the port's fixes; root SSH is off in it until the owner
;;; uncomments one line (opt-in), and it holds no key, so it can be shared
;;; as a dotfile.
;;;
;;; State: template evaluated on the PC for the three systems, with and
;;; without the key line; not yet used on the phone.

(define-module (fxtec-pro1x system common)
  #:use-module (fxtec-pro1x services channels)
  #:use-module (fxtec-pro1x services fde)
  #:use-module (gnu packages linux)        ; procps, util-linux
  #:use-module (gnu packages glib)         ; dbus
  #:use-module (gnu packages compression)  ; gzip
  #:use-module (gnu services)
  #:use-module (gnu services shepherd)
  #:use-module (gnu system file-systems)
  #:use-module (guix gexp)
  #:export (%pro1x-kernel-arguments
            %pro1x-initrd-modules
            %pro1x-initrd
            pro1x-root-file-system
            pro1x-root-authorized-keys
            pro1x-root-key-skeletons
            pro1x-user-config-service
            pro1x-reload-bus-service
            pro1x-pstore-service))

;; The kernel command line and initrd of every Pro¹x system: the mobile
;; system and the recovery (system minimal) boot the same way, so the
;; recovery unlocks the encrypted root with the same passphrase prompt.
(define %pro1x-kernel-arguments
  (list
   ;; No console=ttyMSM0: this phone has no UART device (/dev/ttyMSM0 is
   ;; absent), and Guix's serial getty (term-console) on that console
   ;; failed and was respawned every 10 s (2026-10-30).
   "console=tty1"
   ;; Text console (tuigreet) in landscape, like sway (keyboard out).
   "fbcon=rotate:1"
   ;; 16x32 console font from the start (kernel CONFIG_FONT_TER16x32);
   ;; before, early boot used 8x16 until setfont ran.
   "fbcon=font:TER16x32"
   "loglevel=4"
   ;; Crash logs (pstore, below).  After a panic, reboot after 10 s rather
   ;; than hang until a long press: the long press leaves the RAM unrefreshed
   ;; long enough that most of the saved log decays (2026-12-07).
   "panic=10"
   ;; Store the panic log uncompressed: a few flipped bits then spoil a few
   ;; characters, where they made the whole compressed record unreadable.
   "pstore.compress=none"
   ;; Keep writing kernel messages to the pstore console during suspend and
   ;; resume, where the UFS failures happen.  The text console is not drawn
   ;; then (Sway owns the screen).
   "no_console_suspend"
   ;; Room for 512 messages in /dev/log instead of 10, so that a system log
   ;; that stops reading for a while does not block every program logging to
   ;; it at once.  A socket takes the length when it is made, so it is set
   ;; here, before shepherd makes /dev/log; the queue costs memory only
   ;; while it holds messages.
   "sysctl.net.unix.max_dgram_qlen=512"
   "g_cdc.host_addr=02:50:31:e8:00:01"
   "g_cdc.dev_addr=02:50:31:e8:00:02"))

(define %pro1x-initrd-modules
  '("goodix_ts" "hid-multitouch"))

;; Opens the encrypted root of the layout scripts/flash.sh writes, and
;; boots a plain one as well (services/fde.scm).
(define %pro1x-initrd
  (pro1x-fde-initrd %pro1x-fde-mapped-devices))

(define (pro1x-root-authorized-keys keys)
  "Return openssh authorized-keys entries letting root in with KEYS, a list
of public key files."
  (if (null? keys)
      '()
      `(("root" ,@keys))))

(define (pro1x-root-key-skeletons keys)
  "Return skeleton entries putting the first of KEYS in new homes as
~/.ssh/pro1x-guix.pub."
  (if (null? keys)
      '()
      `((".ssh/pro1x-guix.pub" ,(car keys)))))

(define (pro1x-root-file-system)
  "Return the root file system: btrfs labelled guix, zstd compression (the
images and flash scripts make it)."
  (file-system
    (device (file-system-label "guix"))
    (mount-point "/")
    (type "btrfs")
    (flags '(no-atime))
    ;; Level 1: cheap on this SoC's CPU, most of zstd's gain.
    (options "compress=zstd:1")))

(define (pro1x-user-config module procedure)
  "Return the text of /etc/guix/config.scm for the system that PROCEDURE, a
symbol exported by MODULE, a list of symbols, returns."
  (string-append
   ";;; /etc/guix/config.scm — starting point for your own configuration of
;;; this phone, written by the fxtec-pro1x channel.  To use it:
;;;
;;;   cp /etc/guix/config.scm /etc/guix/channels.scm /etc/guix/home.scm ~/.config/guix/
;;;   guix pull                # then log out and back in once
;;;   sudo guix system reconfigure ~/.config/guix/config.scm
;;;
;;; The port's system comes from the channel, so guix pull brings its fixes;
;;; your changes stay in this file.

(use-modules (gnu)
             " (with-output-to-string (lambda () (write module))) ")

(define base
  (" (symbol->string procedure) "
   ;; Root SSH login by key lets `guix deploy` from a PC update this phone
   ;; (scripts/deploy.sh in the fxtec-pro1x-guix repository).  It is off
   ;; until you uncomment the line below.  ~/.ssh/pro1x-guix.pub is the
   ;; PC's key, put in your home when the phone was flashed; the path is
   ;; relative to this file.
   ;; #:root-ssh-keys (list (local-file \"../../.ssh/pro1x-guix.pub\"))
   ))

;; Your Guix Home (your packages and home files) is in home.scm, next to
;; this file.  To use it: add (gnu services guix) and (fxtec-pro1x home) to
;; use-modules, uncomment the line below, and add
;; (service guix-home-service-type `((\"user\" ,home))) to the services.
;; (include \"home.scm\")

(operating-system
  (inherit base)
  ;; Your changes, for example:
  ;; (timezone \"Europe/Paris\")
  ;; The keyboard's scan interval while a key is held, in ms (default 5):
  ;; shorter catches quicker taps, longer avoids doubled letters.
  ;; (kernel-arguments (cons \"pro1x_aw9523_kbd.poll_ms=5\"
  ;;                         (operating-system-user-kernel-arguments base)))
  ;; (packages (cons (specification->package \"htop\")
  ;;                 (operating-system-packages base)))
  ;; (services (cons (service some-service-type)
  ;;                 (operating-system-user-services base)))
  ;; The port's options; needs (fxtec-pro1x services hardware) in use-modules,
  ;; and only one services field:
  ;; (services
  ;;  (modify-services (operating-system-user-services base)
  ;;    (pro1x-hardware-service-type
  ;;     config => (pro1x-hardware-configuration
  ;;                (inherit config)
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
  ;;                (swap-size \"8G\")
  ;;                Double tap on the touchscreen wakes the panel.
  ;;                (double-tap-wake? #t)
  ;;                Light or dark themes are set in Phosh, which writes into dconf; Sway reuses it.
  ;;                Rows to black out at the panel's top and bottom.
  ;;                (display-top-gap 0)
  ;;                (display-bottom-gap 0)
  ;;                On-screen keyboard: word completion dictionaries besides English, any of
  ;;                \"fr\" \"de\" \"it\" (no Spanish in Guix); quick actions combines them, or off.
  ;;                (keyboard-languages '())
  ;;                Its layouts (xkb names), independent of the dictionaries; quick actions
  ;;                chooses among them.
  ;;                (keyboard-layouts '(\"us\"))
  ;;                A short vibration on each key.
  ;;                (keyboard-haptics? #t)
  ;;                Vibration strength, 1-127 (stock 59): every vibration; higher warms
  ;;                the motor more.
  ;;                (vibration-level 80)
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
  ;;                (camera-triple-press \"pro1x-camera-open\")
  ;;                Apps, by Wayland app_id (swaymsg -t get_tree): portrait or landscape while
  ;;                focused, fullscreen when opened, allowed over the lock screen.
  ;;                (portrait-apps '(\"org.gnome.Calls\" \"org.gnome.Snapshot\"))
  ;;                (landscape-apps '())
  ;;                Apps that turn with the phone while focused, whatever the rotation mode.
  ;;                (sensor-apps '(\"org.pro1x.Camera\"))
  ;;                (fullscreen-apps '(\"org.gnome.Calls\" \"org.pro1x.Camera\" \"org.gnome.Snapshot\"))
  ;;                (lock-screen-apps '(\"org.gnome.Calls\" \"org.pro1x.Camera\"))
  ;;                Notification LED: (EVENT COLOUR) or (EVENT COLOUR BLINK-MS); colours \"red\"
  ;;                \"green\" \"blue\" \"white\" or \"#RRGGBB\"; unlisted events keep feedbackd's.  More
  ;;                events: \"message-missed-email\", \"message-missed-notification\",
  ;;                \"notification-missed-generic\", \"battery-caution\".
  ;;                (notification-leds
  ;;                 '((\"message-missed-sms\" \"blue\") (\"message-missed-instant\" \"blue\")
  ;;                   (\"phone-missed-call\" \"#8000FF\") (\"bell-terminal\" \"white\")))
  ;;                Battery LED: breathing while charging, steady when full or at the limit, a
  ;;                blip every 4 s at or below low-battery-level %; #f turns one off.
  ;;                (charging-led \"#FFA000\")
  ;;                (charged-led \"#00FF00\")
  ;;                (low-battery-led \"#FF4000\")
  ;;                (low-battery-level 15)
  ;;                LED while blank but not locked: (COLOUR LEVEL), level 0-255, or #f.
  ;;                (unlocked-led '(\"white\" 6))
  ;;                LED while suspended, steady: (COLOUR LEVEL), or #f.
  ;;                (sleep-led '(\"#00FFFF\" 6))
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
  ;;                (xkb-layout \"us\")
  ;;                (xkb-variant \"intl\")
  ;;                (xkb-options \"compose:caps\")
  ;;                ' then c types ç instead of ć (the dead ' of us intl, and Compose ' c).
  ;;                Takes effect at the next login.
  ;;                (cedilla? #f)
  ;;                (backlight-timeout 60)))     ; seconds, #f: never
  ;;    (pro1x-usb-network-service-type
  ;;     config => (pro1x-usb-network-configuration
  ;;                (inherit config)
  ;;                (address \"172.16.42.1\")      ; the phone over USB
  ;;                (prefix 24)))
  ;;    (waydroid-service-type
  ;;     config => (waydroid-configuration
  ;;                (inherit config)
  ;;                (autostart? #f)              ; #t: Android starts at login
  ;;                Android's storage seen from the phone, owned by user (#f: not shown),
  ;;                and the phone's folders shown in Android, both sides writing
  ;;                ((SOURCE . TARGET); SOURCE in the user's home or absolute).
  ;;                Multisampling offered to Android's apps through the GPU's cheap path;
  ;;                hidden (#f) because the Adreno 610's small tile memory makes such
  ;;                passes take seconds a frame.  #t shows it again.
  ;;                (gpu-multisample? #f)
  ;;                Mesa's tiled rendering (#t, its default), or untiled (#f) for all of
  ;;                Android: multisampled passes then draw nothing.
  ;;                (gpu-tiling? #t)
  ;;                Apps (package names) rendered untiled while the rest stays tiled.
  ;;                (untiled-apps '())
  ;;                Limits on Android against a runaway app: memory (\"3G\", #f: none), the
  ;;                cores it may use (4: the four slower ones, #f: all), and its CPU priority
  ;;                ('normal, 'low, 'lowest).  Quick actions' Waydroid menu changes them until
  ;;                reboot.  The GPU cannot be limited this way.
  ;;                (memory-limit #f)
  ;;                (cpu-cores #f)
  ;;                (cpu-priority 'normal)
  ;;                Bluetooth LE in Android through the phone's adapter (phone keys, sensors;
  ;;                no audio), and the phone's GPS position for Android apps.
  ;;                (bluetooth? #t)
  ;;                (gps? #t)
  ;;                (user \"user\")
  ;;                (storage-view \"/mnt/waydroid\")
  ;;                (shared-folders '((\"Documents\" . \"Documents\") (\"Downloads\" . \"Download\")
  ;;                                  (\"Music\" . \"Music\") (\"Pictures\" . \"Pictures\")
  ;;                                  (\"Videos\" . \"Movies\") (\"/tmp\" . \"tmp\")))))
  ;;    Or (delete waydroid-service-type): no Waydroid.
  ;;    (pro1x-geoclue-service-type        ; (fxtec-pro1x services geoclue)
  ;;     config => (pro1x-geoclue-configuration
  ;;                (inherit config)
  ;;                Where the Wi-Fi networks seen are sent for a position, only while
  ;;                quick actions' \"Wi-Fi positioning\" is on (off by default).
  ;;                (url \"https://api.beacondb.net/v1/geolocate\")))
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
  ;;                (accel-mount-matrix \"-1, 0, 0; 0, -1, 0; 0, 0, 1\")
  ;;                (disable-recovery? #t)       ; no ADSP restart loop after a crash
  ;;                ;; Platform properties the ADSP asks for by name.
  ;;                (properties '((\"hw_platform\" . \"QRD\")))
  ;;                ;; Only to replace them: the sensor configuration tree, a directory
  ;;                ;; (default device/hexagonfs in the channel), and the daemon's package.
  ;;                ;; (hexagonfs (local-file \"hexagonfs\" #:recursive? #t))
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
  ;;                (schedule \"0 * * * *\")
  ;;                (preserve-min \"1d\")
  ;;                (preserve \"7d 3w\")))
  )
"))

(define pro1x-user-home
  ";;; /etc/guix/home.scm — starting point for your Guix Home on this phone:
;;; your packages and home files.  config.scm includes it (see there), and
;;; the system builds and activates it on each deploy or reconfigure.  Copy
;;; it next to your config.scm.  Your packages go here rather than through
;;; guix install, so a reflash keeps them.  Home files: docs/home.md in the
;;; fxtec-pro1x-guix repository.

(define home
  (pro1x-home
   ;; For example (list \"htop\" \"mosh\"):
   #:packages (specifications->packages (list))
   ;; Guix Home services; fish, for example, with (gnu home services shells)
   ;; in config.scm's use-modules:
   ;; #:services (list (service home-fish-service-type))
   ))
")

(define (pro1x-user-config-service module procedure)
  "Return a service installing /etc/guix/config.scm for PROCEDURE in MODULE,
/etc/guix/home.scm and /etc/guix/channels.scm.

Not through etc-service-type: an /etc entry under guix/ would turn the whole
of /etc/guix into a read-only store link and hide the acl and signing keys
Guix writes there.  Like guix-service-type for its channels.scm, link each
file in place at activation."
  (define files
    `(("config.scm" ,(plain-file "config.scm"
                                 (pro1x-user-config module procedure)))
      ("home.scm" ,(plain-file "home.scm" pro1x-user-home))
      ("channels.scm" ,pro1x-channels-file)))

  (simple-service
   'pro1x-guix-files activation-service-type
   (with-imported-modules '((guix build utils))
     #~(begin
         (use-modules (guix build utils))
         (mkdir-p "/etc/guix")
         (for-each
          (lambda (name file)
            (let ((target (string-append "/etc/guix/" name)))
              ;; A link into the store is ours from an earlier generation;
              ;; anything else was written by hand: keep it as .bak.
              (when (false-if-exception (lstat target))
                (if (and (symbolic-link? target)
                         (store-file-name? (readlink target)))
                    (delete-file target)
                    (rename-file target (string-append target ".bak"))))
              (symlink file target)))
          '#$(map car files)
          (list #$@(map cadr files)))))))

(define pro1x-reload-bus-service
  ;; After a deploy or reconfigure, the running system bus keeps its old
  ;; policy and polkitd its old actions and rules (it watched the previous
  ;; /etc/polkit-1), so new D-Bus services and polkit actions only worked
  ;; after a reboot: UPower exited with "name lost", polkit said "Action
  ;; ... is not registered" (2026-10-30).  At activation, when the bus is
  ;; running, reload its configuration and stop polkitd, which the bus
  ;; starts again on the next request.  At boot the bus is not up yet and
  ;; this does nothing.
  (simple-service
   'pro1x-reload-bus activation-service-type
   #~(when (file-exists? "/run/dbus/system_bus_socket")
       (system* #$(file-append dbus "/bin/dbus-send") "--system"
                "--type=method_call" "--dest=org.freedesktop.DBus"
                "/" "org.freedesktop.DBus.ReloadConfig")
       (system* #$(file-append procps "/bin/pkill") "-x" "polkitd"))))

;;; pstore: the kernel keeps the previous boot's console log, and the log of
;;; an oops or panic, in a RAM area that a warm reset keeps (ramoops, in the
;;; device tree since pro1x-hibernate-debug.patch: 1 MiB of console, 128 KiB
;;; dump records, no pmsg).  Nothing mounted /sys/fs/pstore, so those
;;; records were never read.  At boot, mount it, copy what it holds to
;;; /var/log/pstore/<n>-<time>/ (gzipped, root only), then erase the
;;; records: that frees the dump slots and stops the next boot copying them
;;; again.  <n> counts up; <time> is the newest record's time, UTC, or the
;;; copy's time, or clock-unset while the clock is still at 1970 (no
;;; battery-backed clock).  The ten newest copies are kept, about
;;; 100-200 KiB each.  A power cut or a long power press loses the RAM,
;;; and with it the records ("ramoops: error in header" at boot).
;;;
;;; The kernel drops a crash record whose first line ("====<time>-C") has a
;;; flipped bit, without a word, when the records are read: on 2026-12-07
;;; the panic's record was in RAM, its "====" read "===\xbd", and pstore
;;; showed only the console.  So before mounting, the dump zones that hold
;;; a record (size in their header above 0) are copied raw from /dev/mem to
;;; <copy>/raw-dmesg-zone-<i>.gz: no ECC correction, but readable with
;;; `zcat ... | tr -c '[:print:]\n' .` since panic records are not
;;; compressed (pstore.compress=none).  Copies holding a crash record or a
;;; raw zone are never rotated out.
;;; State: deployed since generation 3xx; raw copy tested by hand on the
;;; phone (2026-12-07), not yet after a crash.

(define pro1x-pstore-copy
  (program-file
   "pro1x-pstore"
   (with-imported-modules '((guix build utils))
     #~(begin
         (use-modules (guix build utils) (ice-9 ftw) (ice-9 rdelim)
                      (ice-9 binary-ports) (rnrs bytevectors)
                      (system foreign) (srfi srfi-1))
         (define pstore "/sys/fs/pstore")
         (define logs "/var/log/pstore")
         (define keep 10)

         (define (ramoops-parameter name)
           (let ((file (string-append "/sys/module/ramoops/parameters/"
                                      name)))
             (and (file-exists? file)
                  (string->number
                   (call-with-input-file file read-line)))))

         ;; The dump zones, which come first in the ramoops area, read
         ;; through /dev/mem (mmap; read() refuses memory outside the
         ;; kernel's map).  Aligned 8-byte reads: the mapping is uncached.
         ;; Returns a list of (zone-number . bytevector) for the zones whose
         ;; header (signature, start, size) says they hold a record.
         (define (pending-dump-zones)
           (let* ((base (ramoops-parameter "mem_address"))
                  (total (ramoops-parameter "mem_size"))
                  (record (ramoops-parameter "record_size"))
                  (others (apply + (filter-map ramoops-parameter
                                               '("console_size"
                                                 "ftrace_size"
                                                 "pmsg_size")))))
             (if (not (and base total record (> record 0)))
                 '()
                 (let* ((count (quotient (- total others) record))
                        (size (* count record))
                        (mmap (pointer->procedure
                               '* (dynamic-func "mmap" (dynamic-link))
                               (list '* size_t int int int long)))
                        (fd (open-fdes "/dev/mem"
                                       (logior O_RDONLY O_SYNC)))
                        ;; PROT_READ, MAP_SHARED.
                        (area (mmap %null-pointer size 1 1 fd base)))
                   (close-fdes fd)
                   (if (= (pointer-address area) (- (expt 2 64) 1))
                       '()
                       (let ((src (pointer->bytevector area size)))
                         (filter-map
                          (lambda (i)
                            (let ((offset (* i record)))
                              (and (> (bytevector-u32-ref
                                       src (+ offset 8) (endianness little))
                                      0)
                                   (let ((zone (make-bytevector record)))
                                     (do ((j 0 (+ j 8)))
                                         ((= j record))
                                       (bytevector-u64-native-set!
                                        zone j
                                        (bytevector-u64-native-ref
                                         src (+ offset j))))
                                     (cons i zone)))))
                          (iota count))))))))

         (define (mounted?)
           (call-with-input-file "/proc/mounts"
             (lambda (port)
               (let loop ()
                 (let ((line (read-line port)))
                   (cond ((eof-object? line) #f)
                         ((string-contains line " /sys/fs/pstore pstore ") #t)
                         (else (loop))))))))

         (define (entries dir)
           (or (scandir dir (lambda (name) (not (member name '("." "..")))))
               '()))

         (define (number-of name)
           (or (string->number (car (string-split name #\-))) 0))

         ;; Read before the mount: the mount is what drops a record with a
         ;; damaged first line.
         (define raw-zones
           (if (mounted?)
               '()
               (catch #t
                 pending-dump-zones
                 (lambda args
                   (format #t "pro1x-pstore: raw copy failed: ~s~%" args)
                   '()))))

         (unless (mounted?)
           (system* #$(file-append util-linux "/bin/mount") "-t" "pstore"
                    "-o" "nosuid,nodev,noexec" "pstore" pstore))

         (let ((records (entries pstore)))
           (unless (and (null? records) (null? raw-zones))
             (let* ((newest (apply max 0
                                   (map (lambda (name)
                                          (stat:mtime
                                           (stat (string-append pstore "/"
                                                                name))))
                                        records)))
                    ;; 2020-01-01: before it, the clock was not set.
                    (time (find (lambda (t) (> t 1577836800))
                                (list newest (current-time))))
                    ;; A sequence number orders the copies even when the
                    ;; clock was not set.
                    (target (format #f "~a/~4,'0d-~a" logs
                                    (+ 1 (apply max 0 (map number-of
                                                           (entries logs))))
                                    (if time
                                        (strftime "%Y%m%d-%H%M%S"
                                                  (gmtime time))
                                        "clock-unset"))))
               (mkdir-p logs)
               (chmod logs #o700)
               (mkdir target)
               (for-each
                (lambda (name)
                  (let ((from (string-append pstore "/" name))
                        (to (string-append target "/" name)))
                    (copy-file from to)
                    (when (zero? (system* #$(file-append gzip "/bin/gzip")
                                          "-9" to))
                      (delete-file from))))
                records)
               (for-each
                (lambda (zone)
                  (let ((to (format #f "~a/raw-dmesg-zone-~a" target
                                    (car zone))))
                    (call-with-output-file to
                      (lambda (port) (put-bytevector port (cdr zone)))
                      #:binary #t)
                    (chmod to #o400)
                    (system* #$(file-append gzip "/bin/gzip") "-9" to)))
                raw-zones)
               (format #t "pro1x-pstore: ~a record(s), ~a raw zone(s) \
copied to ~a~%"
                       (length records) (length raw-zones) target))))

         ;; Copies from ten boots with only console records; the oldest go.
         ;; Copies with a crash record or a raw zone stay.
         (define (crash-copy? name)
           (any (lambda (file)
                  (or (string-prefix? "dmesg-" file)
                      (string-prefix? "raw-" file)))
                (entries (string-append logs "/" name))))
         (let ((copies (sort (remove crash-copy? (entries logs))
                             (lambda (a b) (< (number-of a) (number-of b))))))
           (when (> (length copies) keep)
             (for-each (lambda (name)
                         (delete-file-recursively
                          (string-append logs "/" name)))
                       (take copies (- (length copies) keep)))))))))

(define pro1x-pstore-service
  (simple-service
   'pro1x-pstore shepherd-root-service-type
   (list (shepherd-service
          (provision '(pro1x-pstore))
          (requirement '(file-systems))
          (one-shot? #t)
          (documentation "Mount /sys/fs/pstore and keep the previous boot's
pstore records in /var/log/pstore.")
          (start #~(lambda _
                     (system* #$pro1x-pstore-copy)
                     #t))))))
