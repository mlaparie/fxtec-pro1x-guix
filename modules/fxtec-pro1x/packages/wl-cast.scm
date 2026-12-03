;;; fxtec-pro1x/packages/wl-cast.scm — wl-cast, the author's browser stream
;;; (codeberg.org/mlaparie/wl-cast, AGPL-3.0-or-later), packaged here to be
;;; tried in quick actions beside pro1x-stream's browser streams, which it
;;; is to replace once validated (author, 2026-11-22).  The port's buttons
;;; and hook for it: device/sway/wl-cast-{buttons,hook}, in etc/xdg/wl-cast.
;;;
;;; wl-cast: a Wayland screen in a browser, with touch, keys and sound.
;;;
;;; wl-cast-capture copies a wlroots output into GPU buffers, converts it to
;;; NV12 straight into a V4L2 hardware encoder's buffers and writes H.264;
;;; wl-cast-server serves the page and the stream by WebRTC and plays the
;;; viewer's input on virtual devices; wl-cast starts and stops it.
;;;
;;; Tested state: built for aarch64 from the author's private channel and
;;; used on the Pro¹x from the user profile (2026-11-22); not yet from here.
;;; The root tools in wl-cast-cert's PATH (certbot, nft): not yet built.

(define-module (fxtec-pro1x packages wl-cast)
  #:use-module (gnu packages admin)
  #:use-module (gnu packages base)
  #:use-module (gnu packages bash)
  #:use-module (gnu packages curl)
  #:use-module (gnu packages gawk)
  #:use-module (gnu packages freedesktop)
  #:use-module (gnu packages gl)
  #:use-module (gnu packages glib)
  #:use-module (gnu packages gstreamer)
  #:use-module (gnu packages linux)
  #:use-module (gnu packages networking)
  #:use-module (gnu packages pkg-config)
  #:use-module (gnu packages pulseaudio)
  #:use-module (gnu packages python)
  #:use-module (gnu packages python-xyz)
  #:use-module (gnu packages tls)
  #:use-module (gnu packages video)
  #:use-module (gnu packages web)
  #:use-module ((gnu packages window-management) #:select (wl-mirror))
  #:use-module (gnu packages xdisorg)
  #:use-module (guix build-system gnu)
  #:use-module (guix gexp)
  #:use-module (guix git-download)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (guix packages)
  #:use-module (guix utils))

(define-public wl-cast
  (let ((commit "29bee3e9eaf9a25b39edef65d0cc4f3367c8018e")
        (revision "0"))
    (package
      (name "wl-cast")
      (version (git-version "0.1" revision commit))
      (source
       (origin
         (method git-fetch)
         (uri (git-reference
               (url "https://codeberg.org/mlaparie/wl-cast")
               (commit commit)))
         (file-name (git-file-name name version))
         (sha256
          (base32 "12b2vd7qvkm2wc079vcqyichw4a18va3fc7q0br6frvmqvjj39p3"))))
      (build-system gnu-build-system)
      (arguments
       (list
        #:tests? #f
        #:make-flags
        #~(list (string-append "CC=" #$(cc-for-target))
                (string-append "PREFIX=" #$output))
        #:phases
        #~(modify-phases %standard-phases
            (delete 'configure)
            ;; wl-cast runs "sudo -n wl-cast-cert" with the path it finds,
            ;; its own store path first, which the system's sudoers line
            ;; (the profile's path) does not match: "sudo: a password is
            ;; required", no HTTPS name, and the car fell back to the
            ;; Tailscale Funnel link through the internet, where the video
            ;; lagged and froze (2026-12-03).  The profile's path first.
            (add-before 'install 'cert-from-profile
              (lambda _
                (substitute* "wl-cast"
                  (("cert=\\$\\(command -v wl-cast-cert\\)")
                   "cert=/run/current-system/profile/bin/wl-cast-cert; [ -x \"$cert\" ] || cert=$(command -v wl-cast-cert)"))))
            ;; The redirect of the hotspot's 443 to the stream's 8443: the
            ;; Pro1x's kernel has no NFT_REDIR ("Could not process rule: No
            ;; such file or directory"), but NFT_NAT.  A dnat to the
            ;; hotspot's own address (ap0 beside a Wi-Fi network, else
            ;; wlan0) does the same; the name's address is not the phone's
            ;; (2026-12-03).
            (add-before 'install 'redirect-as-dnat
              (lambda _
                (substitute* "wl-cast-cert"
                  (("^    nft delete table ip wl_cast 2>/dev/null [|][|] true" all)
                   (string-append
                    "    hotspot=$(for i in ap0 wlan0; do ip -4 -o addr show dev $i 2>/dev/null; done | awk '{ sub(\"/.*\", \"\", $4); print $4; exit }')\n"
                    all))
                  (("redirect to :8443")
                   "dnat to $hotspot:8443"))
                ;; The stream (the user) must reach tls/key.pem: with a root
                ;; umask of 077, /var/lib/wl-cast was root-only, and the
                ;; stream served its self-signed certificate, which the car
                ;; refused (NET::ERR_CERT_AUTHORITY_INVALID, 2026-12-03).
                (substitute* "wl-cast-cert"
                  (("^    mkdir -p \"\\$dir\"" all)
                   (string-append all "\n    chmod 755 \"${dir%/*}\" \"$dir\"")))))
            (add-after 'install 'wrap
              (lambda* (#:key inputs #:allow-other-keys)
                (let* ((bin (string-append #$output "/bin"))
                       (in (lambda (dir names)
                             (map (lambda (p)
                                    (string-append (assoc-ref inputs p) dir))
                                  names)))
                       (path (cons* bin
                                    ;; ip and iw are in sbin.
                                    (string-append (assoc-ref inputs "iproute2")
                                                   "/sbin")
                                    (string-append (assoc-ref inputs "iw")
                                                   "/sbin")
                                    (in "/bin" '("jq" "wf-recorder" "curl"
                                                 "openssl" "wl-mirror"
                                                 "pipewire" "brightnessctl"
                                                 "procps" "pulseaudio")))))
                  (patch-shebang (string-append bin "/wl-cast-server")
                                 (list (string-append
                                        (assoc-ref inputs "python") "/bin")))
                  (wrap-program (string-append bin "/wl-cast-server")
                    `("GUIX_PYTHONPATH" prefix (,(getenv "GUIX_PYTHONPATH")))
                    `("GI_TYPELIB_PATH" ":" prefix
                      ,(in "/lib/girepository-1.0"
                           '("glib" "gobject-introspection" "gstreamer"
                             "gst-plugins-base" "gst-plugins-bad")))
                    `("GST_PLUGIN_SYSTEM_PATH" ":" prefix
                      ,(in "/lib/gstreamer-1.0"
                           '("gstreamer" "gst-plugins-base" "gst-plugins-good"
                             "gst-plugins-bad" "libnice" "pipewire")))
                    `("PATH" ":" prefix ,path))
                  ;; swaymsg comes from the session, the compositor's own.
                  (for-each (lambda (f)
                              (wrap-program (string-append bin "/" f)
                                `("PATH" ":" prefix ,path)))
                            '("wl-cast" "wl-cast-screen" "wl-cast-output"))
                  ;; wl-cast-cert and the DNS scripts run as root through
                  ;; sudo, with a bare environment: certbot and nft are in
                  ;; no profile of the system, curl and openssl neither.
                  (for-each (lambda (f)
                              (wrap-program (string-append bin "/" f)
                                `("PATH" ":" prefix
                                  ,(cons* (string-append (assoc-ref inputs "nftables")
                                                         "/sbin")
                                          ;; ip, for the hotspot's address.
                                          (string-append (assoc-ref inputs "iproute2")
                                                         "/sbin")
                                          (in "/bin" '("certbot" "curl" "openssl"
                                                       "coreutils" "gawk" "grep"
                                                       "sed"))))))
                            '("wl-cast-cert" "wl-cast-dns-cloudflare"
                              "wl-cast-dns-desec" "wl-cast-dns-porkbun")))))
            (add-after 'wrap 'install-examples
              (lambda _
                (copy-recursively
                 "examples"
                 (string-append #$output "/share/doc/wl-cast/examples")))))))
      (native-inputs (list pkg-config wayland-protocols wlr-protocols))
      (inputs
       (list bash-minimal brightnessctl certbot coreutils curl gawk glib
             gobject-introspection grep gst-plugins-bad gst-plugins-base
             gst-plugins-good gstreamer iproute iw jq libdrm libnice mesa
             nftables openssl pipewire procps python python-evdev pulseaudio
             python-pygobject sed wayland wf-recorder wl-mirror))
      (home-page "https://codeberg.org/mlaparie/wl-cast")
      (synopsis "Use a Wayland screen from a browser, with touch and sound")
      (description "wl-cast streams a wlroots output to a web browser by
WebRTC, with its sound, and plays the viewer's touches and keys on the host
through virtual input devices.  The capture converts each frame on the GPU
straight into a V4L2 hardware H.264 encoder's buffers, with no CPU copy.")
      (license license:agpl3+))))
