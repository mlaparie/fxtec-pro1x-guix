;;; Waydroid: Android in an LXC container, on the Pro1X's own kernel.
;;;
;;; After phodina's Guix series (bug #51737, v3 of 2022-10-29, never merged;
;;; first as a gist, waydroid/waydroid#258), brought to current versions:
;;; libglibutil, libgbinder and gbinder-python, and Waydroid itself.  The
;;; kernel needs nothing more: binder, binderfs and PSI are in
;;; device/kernel/config.aarch64 already (from the NixOS port).
;;;
;;; The Android image is not packaged: `sudo waydroid init' downloads
;;; LineageOS, plain (VANILLA) or with Google's apps (`-s GAPPS').  The
;;; container starts through D-Bus activation (id.waydro.Container), as
;;; upstream does without systemd; services/waydroid.scm installs its bus
;;; and polkit policies.

(define-module (fxtec-pro1x packages waydroid)
  #:use-module (gnu packages)
  #:use-module (gnu packages base)
  #:use-module (gnu packages bash)
  #:use-module (gnu packages bison)
  #:use-module (gnu packages dns)
  #:use-module (gnu packages flex)
  #:use-module (gnu packages gawk)
  #:use-module (gnu packages glib)
  #:use-module (gnu packages linux)
  #:use-module (gnu packages pkg-config)
  #:use-module (gnu packages python)
  #:use-module (gnu packages python-build)
  #:use-module (gnu packages python-xyz)
  #:use-module (gnu packages virtualization)
  #:use-module (gnu packages xdisorg)
  #:use-module (guix build-system gnu)
  #:use-module (guix build-system pyproject)
  #:use-module (guix gexp)
  #:use-module (guix git-download)
  #:use-module (guix packages)
  #:use-module (guix utils)
  #:use-module ((guix licenses) #:prefix license:))

;; Both Sailfish libraries install under DESTDIR/usr; with DESTDIR the
;; output, usr/ is dropped from the paths.
(define (sailfish-library-phases pc-file)
  #~(modify-phases %standard-phases
      (delete 'configure)
      (add-after 'unpack 'drop-usr
        (lambda _
          (substitute* "Makefile"
            (("usr/") ""))
          (substitute* #$pc-file
            (("/usr/include") (string-append #$output "/include")))))
      (add-after 'install 'install-dev
        (lambda* (#:key make-flags #:allow-other-keys)
          (apply invoke "make" "install-dev" make-flags)))
      (replace 'check
        (lambda* (#:key tests? make-flags #:allow-other-keys)
          (when tests?
            (apply invoke "make" "-C" "unit" "test" make-flags))))))

(define-public libglibutil
  (package
    (name "libglibutil")
    (version "1.0.83")
    (source (origin
              (method git-fetch)
              (uri (git-reference
                    (url "https://github.com/sailfishos/libglibutil")
                    (commit version)))
              (file-name (git-file-name name version))
              (sha256
               (base32
                "0i8gdr4y6avpx0a3i0n4fcfnbrk00vwxbzx1z8z131yqw3ibim55"))))
    (build-system gnu-build-system)
    (arguments
     (list #:tests? #f                  ;the unit tests need a writable /dev/shm
           #:make-flags
           #~(list (string-append "CC=" #$(cc-for-target))
                   (string-append "DESTDIR=" #$output)
                   "LIBDIR=lib")
           #:phases (sailfish-library-phases "libglibutil.pc.in")))
    (native-inputs (list pkg-config))
    (propagated-inputs (list glib))     ;libglibutil.pc requires glib-2.0
    (home-page "https://github.com/sailfishos/libglibutil")
    (synopsis "Library of GLib utilities")
    (description "libglibutil collects GLib utilities that libgbinder and
other Sailfish OS libraries use: logging, ring buffers, weak references and
more.")
    (license license:bsd-3)))

(define-public libgbinder
  (package
    (name "libgbinder")
    (version "1.1.55")
    (source (origin
              (method git-fetch)
              (uri (git-reference
                    (url "https://github.com/mer-hybris/libgbinder")
                    (commit version)))
              (file-name (git-file-name name version))
              (sha256
               (base32
                "00rbwmkh9jq7hp1a8g9nml43dymjfd4lsf9znvdi64ylamfxwhnn"))))
    (build-system gnu-build-system)
    (arguments
     (list #:tests? #f                  ;the unit tests need /dev/binder
           #:make-flags
           #~(list (string-append "CC=" #$(cc-for-target))
                   (string-append "DESTDIR=" #$output)
                   "LIBDIR=lib")
           #:phases (sailfish-library-phases "libgbinder.pc.in")))
    (native-inputs (list bison flex pkg-config))
    (propagated-inputs (list glib libglibutil)) ;Requires.private
    (home-page "https://github.com/mer-hybris/libgbinder")
    (synopsis "GLib-style interface to Android's binder")
    (description "libgbinder talks to Android's binder IPC from GLib
programs: the event loop integration, 32- or 64-bit binder detected at run
time, asynchronous transactions, and a stable service manager API.")
    (license license:bsd-3)))

(define-public python-gbinder
  ;; 1.3.1 has no tag.  1.1.1, the last tag, crashed Waydroid's session
  ;; (a segfault) at the first notification with an image: its
  ;; read_byte_array returned the raw pointer as a Python object; fixed by
  ;; b39fb9a, and Waydroid 1.6.3 expects the bytes it now returns.
  (let ((commit "86b8feba4cacd0952b010d1c3af6a29a0c146ced")
        (revision "0"))
    (package
      (name "python-gbinder")
      (version (git-version "1.3.1" revision commit))
      (source (origin
                (method git-fetch)
                (uri (git-reference
                      (url "https://github.com/waydroid/gbinder-python")
                      (commit commit)))
                (file-name (git-file-name name version))
                (sha256
                 (base32
                  "080bvw3954g6q5y28wr4yxjl1r4743wkc71r7j1gi2fq7hcsyyvd"))))
      (build-system pyproject-build-system)
      (arguments
       (list #:tests? #f))                ;the tests need /dev/binder
      ;; setup.py runs Cython on gbinder.pyx itself.
      (native-inputs (list pkg-config python-cython python-setuptools))
      (inputs (list libgbinder))
      (home-page "https://github.com/waydroid/gbinder-python")
      (synopsis "Python bindings for libgbinder")
      (description "This package provides Python bindings for libgbinder, the
binder library that Waydroid talks to Android with.")
      (license license:gpl3+))))

(define-public waydroid
  (package
    (name "waydroid")
    (version "1.6.3")
    (source (origin
              (method git-fetch)
              (uri (git-reference
                    (url "https://github.com/waydroid/waydroid")
                    (commit version)))
              (file-name (git-file-name name version))
              (sha256
               (base32
                "1kkk83ww4v1p6glnnf4s9s2rfh5vmblvszhn17j4pyqnl950v1nm"))))
    (build-system gnu-build-system)
    (arguments
     (list
      #:tests? #f                       ;no tests
      #:make-flags
      #~(list (string-append "PREFIX=" #$output)
              (string-append "SYSCONFDIR=" #$output "/etc")
              "USE_SYSTEMD=0"
              "USE_NFTABLES=1")
      #:phases
      #~(modify-phases %standard-phases
          (delete 'configure)
          (delete 'build)
          (add-after 'install 'fix-paths
            (lambda* (#:key inputs #:allow-other-keys)
              (let ((lib (string-append #$output "/lib/waydroid")))
                ;; D-Bus activation runs the container manager.  Upstream's
                ;; Exec has a -w that 1.6.3's parser rejects ("unrecognized
                ;; arguments"); with systemd it never runs, SystemdService
                ;; does.
                (substitute* (string-append
                              #$output
                              "/share/dbus-1/system-services/id.waydro.Container.service")
                  (("/usr/bin/waydroid -w") (string-append #$output "/bin/waydroid"))
                  (("^SystemdService=.*") ""))
                (substitute* (find-files (string-append #$output "/share/applications")
                                         "\\.desktop$")
                  (("/usr/bin/waydroid") (string-append #$output "/bin/waydroid")))
                ;; Android never reads the host's kernel log: /proc/kmsg
                ;; is /dev/null in the container.  Its reads take lines
                ;; away from the host's reader; Android 11's logd took them
                ;; from shepherd's system log and every syslog writer then
                ;; blocked (the phone unreachable).  waydroid init and
                ;; upgrade copy this file into the container's config.
                (let ((port (open-file (string-append lib "/data/configs/config_base")
                                       "a")))
                  (display "\nlxc.mount.entry = /dev/null proc/kmsg none bind,optional 0 0\n"
                           port)
                  (close-port port))
                ;; The network script runs dnsmasq, ip and nft, awk and
                ;; getent.
                (wrap-program (string-append lib "/data/scripts/waydroid-net.sh")
                  `("PATH" ":" prefix
                    ,(map (lambda (p) (string-append p "/bin"))
                          (list #$coreutils #$dnsmasq #$iproute #$nftables
                                #$kmod #$util-linux #$gawk
                                #$glibc)))
                  `("PATH" ":" prefix
                    ,(map (lambda (p) (string-append p "/sbin"))
                          (list #$dnsmasq #$iproute #$nftables #$kmod)))))))
          (add-after 'fix-paths 'wrap
            (lambda* (#:key inputs outputs #:allow-other-keys)
              (let ((script (string-append #$output "/lib/waydroid/waydroid.py")))
                ;; bin/waydroid is a symbolic link to waydroid.py, which
                ;; finds its modules next to its real path.  D-Bus starts
                ;; it with no PATH: it runs sh, sed, pidof, coreutils,
                ;; modprobe, mount and the lxc tools.
                (wrap-program script
                  `("GUIX_PYTHONPATH" ":" prefix
                    (,(getenv "GUIX_PYTHONPATH")))
                  `("PATH" ":" prefix
                    ,(map (lambda (p) (string-append p "/bin"))
                          (list #$lxc #$util-linux #$kmod #$coreutils
                                #$iproute #$bash-minimal #$sed #$procps)))
                  `("PATH" ":" prefix
                    ,(map (lambda (p) (string-append p "/sbin"))
                          (list #$lxc #$util-linux #$kmod #$iproute))))))))))
    (inputs
     (list bash-minimal
           coreutils
           dnsmasq
           gawk
           iproute
           kmod
           lxc
           nftables
           procps
           python
           python-dbus
           python-gbinder
           python-pyclip
           python-pygobject
           sed
           util-linux))
    (supported-systems '("aarch64-linux" "x86_64-linux"))
    (home-page "https://waydro.id")
    (synopsis "Android in a container")
    (description
     "Waydroid runs a full Android system, based on LineageOS, in an LXC
container with Linux namespaces, and shows its apps as Wayland windows.  The
Android image is downloaded by @command{waydroid init}.")
    (license license:gpl3)))
