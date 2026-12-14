;;; fxtec-pro1x/packages/kernel.scm — Linux 7.3 for the F(x)tec Pro1X (SM6115)
;;;
;;; The source is the sm6115-mainline tree (not linux-libre).  Build infra-
;;; structure is borrowed from the nonguix `linux` package so we skip deblob-
;;; bing.  To get the sha256 after the first attempt:
;;;   guix build --system=aarch64-linux linux-pro1x -L modules
;;; Guix will print the expected hash on failure.

(define-module (fxtec-pro1x packages kernel)
  #:use-module (fxtec-pro1x files)
  #:use-module (gnu packages linux)
  #:use-module (nongnu packages linux)
  #:use-module (guix build-system gnu)
  #:use-module (guix download)
  #:use-module (guix gexp)
  #:use-module (guix packages)
  #:use-module (guix utils)
  #:use-module (ice-9 ftw)
  #:use-module ((guix licenses) #:prefix license:)
  #:export (linux-pro1x))

;;; The device patches: moWerk's 7.3 series (patches-7.3/), then ours
;;; (patches/; the 7.1 list that was there is in git history, tag pre-7.3).
(define %pro1x-patch-dir
  (repository-file "device/kernel/patches/"))

(define %pro1x-7.3-patch-dir
  (repository-file "device/kernel/patches-7.3/"))

(define %pro1x-patches
  ;; Kernel 7.3 (branch kernel-7.3): moWerk's series, in file-name order
  ;; (device/kernel/patches-7.3/README.md: origin, what is left out), then
  ;; ours.
  (append
   (map (lambda (f)
          (local-file (string-append %pro1x-7.3-patch-dir f) f))
        (scandir %pro1x-7.3-patch-dir
                 (lambda (f) (string-suffix? ".patch" f))))
   (map (lambda (n)
          (local-file (string-append %pro1x-patch-dir "pro1x-" n ".patch")
                      (string-append "pro1x-" n ".patch")))
        ;; Ours: panel and DPU gaps (NixOS port, module parameters, off by
        ;; default); the modem's QRTR data for user space wakes a suspended
        ;; system, only from the listed ports (v4; pro1x-sleep lists voice
        ;; and SMS).
        ;; Ours on his charger: staying awake while charging (0040) as a
        ;; switch, awake_charging (config.scm charging-awake?).
        ;; The keyboard backlight on at boot, for the passphrase prompt.
        ;; Dawid Wróbel's QSEECOM TEE driver (not upstream): loads and
        ;; drives QSEE trusted apps, here the fingerprint TA.
        ;; moWerk's fixes for it (sailfishos-pro1x-mainline 05b2d7b,
        ;; kernel/patches-fp 0002-0004, GPL-2.0): a firmware status from the
        ;; SHM bridge call no longer passes as a pointer (an oops), the
        ;; listener loop gives up after 16 failed rounds, not 256 served ones
        ;; (the template store needs more), and an INOUT request is copied
        ;; back (the TA answers in place).  Without the first two, reading a
        ;; store of several templates hangs the phone.
        ;; The IMX582's whole array 4x4 binned (1984x1488): a fast 4:3
        ;; viewfinder that shows all of a 12 MP photo.
        ;; The rear module's calibration EEPROM, for lens shading.
        ;; The lens driver ramps large focus moves (no clack).
        ;; The SMP2P sleep state driver makes no wakeups while hibernating
        ;; (the ADSP's sensor raises aborted every hibernation).
        ;; Hibernation debugging: a kept console log (ramoops), progress
        ;; lines while making the snapshot, a watchdog that can stay on.
        ;; The GPU loads its zap shader again after hibernation.
        ;; Bluetooth LE connections are made by a WCN3990 whose duplicates
        ;; filter hid the peer from them (the Tesla phone key).
        ;; A hotspot on 5 GHz beside a 5 GHz Wi-Fi network: the country of
        ;; the access point lifts no-IR (ath kept it for a card with an
        ;; EEPROM country).
        ;; The NFC controller (NXP, NCI 2.0) on I2C1, for nxp-nci, and the
        ;; stock start-up settings it loses at each power cycle (clock,
        ;; antenna supply TVDD config 2, RF tuning; moWerk's capture).
        ;; A sysfs node to send one raw NCI command, so user space can set
        ;; LA_NFCID1 and enter listen mode to replay a badge's UID
        ;; (pro1x-nfc-listen; nci_cmd not exposed by the NFC netlink API).
        ;; nfc-data adds /dev/nxp-nci, a DATA path for Type-4 card emulation
        ;; (pro1x-nfc-emulate); EXPERIMENTAL, never run, needs its own CI build.
        ;; nfc-robust makes power-up a real VEN reset and self-heals a chip
        ;; that stopped answering I2C (which hung the driver in D state on an
        ;; unbind/rebind); EXPERIMENTAL, never run, needs its own CI build.
        ;; UFS resume after suspend (2026-12-05 and 12-07: the UFS PHY never
        ;; became ready on one resume, the root file system was lost): the
        ;; PHY waits up to 1 s for ready, as the stock driver does, and logs
        ;; its state when ready comes late or never (qmp-ufs-pcs-wait, in
        ;; the kernel since gen 372, never exercised).  Since 2026-12-13 the
        ;; PHY rails are voted as the stock tree does (ufs-phy-supplies:
        ;; L4A 0.925 V and the PHY loads sent to the RPM, so the LDO runs in
        ;; high-power mode at the cold start a resume is; ufs-refclk-supply:
        ;; L18A 1.232 V, the UFS reference clock pad).  Linux starts the UFS
        ;; PHY from unpowered rails only at a resume from spm_lvl 5; at boot
        ;; the bootloader's votes are still applied.  Not yet run.
        ;; Deep sleep debugging (smd-rpm-sleep-set): the RPM sleep set as the
        ;; kernel last wrote it, in debugfs qcom_smd_rpm/{active,sleep}_set,
        ;; and printed at each suspend with qcom_smd_rpm.log_sleep_set=1; a
        ;; vote left there keeps the SoC out of vlow/vmin (2026-12-14: vmin
        ;; never counted; the modem is the master that never sleeps).  Debug
        ;; only, no behaviour change; not yet built.
        '("panelgap" "dpugap" "qrtr-modem-wake" "charger-awake-switch"
          "kbd-backlight-on" "qseecom-tee" "tzmem-bridge-errno"
          "qseecom-listener-rounds" "qseecom-inout" "imx582-4x3" "imx582-48mp"
          "camera-eeprom" "dw9800-ramp" "sleepstate-hibernate"
          "hibernate-debug" "adreno-zap-hibernate"
          "bt-le-conn-nodup" "ath-country-ie-no-ir"
          "nfc" "nfc-init" "nfc-replay" "nfc-data" "nfc-robust"
          "qmp-ufs-pcs-wait" "ufs-phy-supplies" "ufs-refclk-supply"
          "smd-rpm-sleep-set"))))

(define-public linux-pro1x
  (package
    (inherit linux)                           ; nonguix `linux`, no deblob
    (name "linux-pro1x")
    (version "7.3.0")
    (source
     (origin
       (method url-fetch)
       ;; Mainline v7.3, as moWerk's series expects.
       (uri "https://cdn.kernel.org/pub/linux/kernel/v7.x/linux-7.3.tar.xz")
       (sha256
        (base32 "0ls902gz6h1ydcnwx2zzdcglg52f14hmaxk2ncg341hfy4j3qdl7"))
       (patches %pro1x-patches)))
    (supported-systems '("aarch64-linux"))
    (arguments
     (substitute-keyword-arguments (package-arguments linux)
       ((#:make-flags _)
        #~(list "ARCH=arm64"
                "CROSS_COMPILE=aarch64-linux-gnu-"))
       ((#:phases phases)
        #~(modify-phases #$phases
            (add-after 'unpack 'fix-hardcoded-bin-sh
              (lambda _
                (substitute* "arch/arm64/tools/Makefile"
                  (("/bin/sh") "sh"))))

            (replace 'configure
              (lambda _
                (copy-file
                 #$(local-file (repository-file "device/kernel/config.aarch64")
                               "pro1x.config")
                 ".config")
                ;; What the 7.3 series needs on top (pro1x-7.3.fragment).
                (invoke "sh" "-c"
                        (string-append
                         "cat "
                         #$(local-file (repository-file
                                        "device/kernel/pro1x-7.3.fragment")
                                       "pro1x-7.3.fragment")
                         " >> .config"))
                (invoke "make" "ARCH=arm64" "olddefconfig")))))))
    (synopsis "Linux kernel for the F(x)tec Pro1X (QX1050 / SM6115)")
    (description
     "Mainline Linux 7.3 with moWerk's Pro1-X series, with device patches
for the F(x)tec Pro1X: AW9523B keyboard matrix, BOE DSI panel (60 Hz),
Goodix GT9286 touch, WCN3950 Bluetooth, AW86224 haptics, q6voice DSP bridge,
IMX582/DW9800 rear camera, S5K4H7 front camera, LED controllers, PM and more.")
    (license license:gpl2)))
