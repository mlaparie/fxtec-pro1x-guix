;;; fxtec-pro1x/services/geoclue.scm — GeoClue, Wi-Fi positioning only
;;;
;;; GeoClue answers "where am I" from the Wi-Fi networks in range, asking a
;;; location service (BeaconDB by default) over the network.  Guix's own
;;; geoclue-service-type leaves GeoClue's other sources on: its modem GPS
;;; source would turn the GPS on behind quick actions' Location, and its
;;; 3G source sends the cell towers too.  This one writes the whole
;;; configuration: Wi-Fi only, nothing submitted, and only the applications
;;; listed get a position without asking.
;;;
;;; The one listed by default is waydroid-host-stack's waydroid-geoclue-fix,
;;; which pro1x-waydroid-bt runs while Android has no GPS fix and quick
;;; actions' "Wi-Fi positioning" is on (off by default): only then do
;;; GeoClue's Wi-Fi scans go to the location service.
;;;
;;; State: see the commit adding it.

(define-module (fxtec-pro1x services geoclue)
  #:use-module ((gnu packages admin) #:select (shadow))
  #:use-module (gnu packages gnome)        ; geoclue, glib-networking,
                                           ; gsettings-desktop-schemas
  #:use-module (gnu services)
  #:use-module (gnu services dbus)
  #:use-module (gnu system shadow)
  #:use-module (guix gexp)
  #:use-module (guix records)
  #:export (pro1x-geoclue-configuration
            pro1x-geoclue-configuration?
            pro1x-geoclue-url
            pro1x-geoclue-applications
            pro1x-geoclue-service-type))

(define-record-type* <pro1x-geoclue-configuration>
  pro1x-geoclue-configuration make-pro1x-geoclue-configuration
  pro1x-geoclue-configuration?
  (geoclue pro1x-geoclue-package (default geoclue))
  ;; The location service, given the Wi-Fi networks seen (Ichnaea API).
  (url pro1x-geoclue-url
       (default "https://api.beacondb.net/v1/geolocate"))
  ;; Desktop IDs given a position without asking, as system components.
  (applications pro1x-geoclue-applications
                (default '("waydroid-gps-forward"))))

(define (pro1x-geoclue-file config)
  (plain-file "geoclue.conf"
              (string-append
               ;; GeoClue 2.7 answers no client until an agent of its user
               ;; is registered; pro1x-waydroid-bt runs the demo agent
               ;; during its query.  The listed applications need no
               ;; agent's consent.
               "[agent]\nwhitelist=geoclue-demo-agent\n"
               "[wifi]\nenable=true\n"
               "url=" (pro1x-geoclue-url config) "\n"
               "submit-data=false\n"
               (string-concatenate
                (map (lambda (source)
                       (string-append "[" source "]\nenable=false\n"))
                     '("3g" "cdma" "modem-gps" "network-nmea" "compass"
                       "static-source")))
               (string-concatenate
                (map (lambda (id)
                       (string-append "[" id "]\nallowed=true\nsystem=true\n"
                                      "users=\n"))
                     (pro1x-geoclue-applications config))))))

(define (pro1x-geoclue-dbus-services config)
  (let ((geoclue (pro1x-geoclue-package config)))
    ;; Started by D-Bus with an empty environment, GeoClue found no TLS
    ;; module (its HTTPS queries got no answer), then no GSettings schemas
    ;; for its proxy settings (it aborted) (2026-12-04).
    (list (wrapped-dbus-service geoclue "libexec/geoclue"
                                `(("GEOCLUE_CONFIG_FILE"
                                   ,(pro1x-geoclue-file config))
                                  ("GIO_EXTRA_MODULES"
                                   ,(file-append glib-networking
                                                 "/lib/gio/modules"))
                                  ("SSL_CERT_DIR" "/etc/ssl/certs")
                                  ("XDG_DATA_DIRS"
                                   ,(file-append gsettings-desktop-schemas
                                                 "/share"))
                                  ("GSETTINGS_BACKEND" "memory")))
          ;; GeoClue 2.7 puts its bus policy in share/dbus-1/system.d,
          ;; which the wrapper leaves out: every call was rejected
          ;; (2026-12-04).
          (computed-file "geoclue-dbus-policy"
                         #~(begin
                             (mkdir #$output)
                             (mkdir (string-append #$output "/share"))
                             (mkdir (string-append #$output "/share/dbus-1"))
                             (symlink #$(file-append geoclue
                                                     "/share/dbus-1/system.d")
                                      (string-append #$output
                                                     "/share/dbus-1/system.d")))))))

(define %pro1x-geoclue-accounts
  (list (user-group (name "geoclue") (system? #t))
        (user-account
         (name "geoclue")
         (group "geoclue")
         ;; wpa_supplicant's D-Bus policy lets netdev ask for its scans.
         (supplementary-groups '("netdev"))
         (system? #t)
         (comment "GeoClue daemon user")
         (home-directory "/var/empty")
         (shell (file-append shadow "/sbin/nologin")))))

(define pro1x-geoclue-service-type
  (service-type
   (name 'pro1x-geoclue)
   (extensions
    (list (service-extension dbus-root-service-type
                             pro1x-geoclue-dbus-services)
          (service-extension account-service-type
                             (const %pro1x-geoclue-accounts))))
   (default-value (pro1x-geoclue-configuration))
   (description "GeoClue with Wi-Fi positioning only (BeaconDB by default),
nothing submitted, and a position only for the listed applications.")))
