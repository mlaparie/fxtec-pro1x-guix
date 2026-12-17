;;; fxtec-pro1x/system/rescue.scm — a rescue system that runs from RAM
;;;
;;; For a phone whose userdata no longer boots at all (no generation, not
;;; the Recovery entry): an Android boot image holding the port's kernel and
;;; a small initramfs, started by the owner from the stock fastboot screen
;;; with `fastboot boot pro1x-rescue.img'.  It loads into RAM and writes
;;; nothing to the phone; the next power-on boots as before.
;;;
;;; The initramfs (BusyBox init and shell) gives:
;;;   - a root shell on the panel (tty1, keyboard out; tty2 with Alt+F2),
;;;     plain US layout, no keyd;
;;;   - USB Ethernet at 172.16.42.1 (the kernel's g_cdc, as on the systems),
;;;     DHCP for the PC, and SSH as root (Dropbear): by key when the image is
;;;     built with one, else by the password 123456 (CI's image); the host key
;;;     is made at each boot;
;;;   - pro1x-unlock: opens the LUKS2 root (passphrase), mounts it at /mnt
;;;     and the plain boot area (kernels, U-Boot's menu files) at /boot;
;;;   - cryptsetup, btrfs, e2fsck and the other e2fsprogs tools, rsync, and
;;;     BusyBox (vi, tar, losetup, fdisk, dd, ...).
;;; See docs/troubleshoot.md, "Truly broken phone".
;;;
;;; The boot image is laid out as scripts/flash.sh lays out U-Boot's, which
;;; the stock bootloader (ABL) boots: header v0, page size 4096, the kernel
;;; gzipped with the device tree appended; the kernel command line is the
;;; systems' (system common).  The console blanks after 5 minutes (OLED).
;;;
;;; Build (the kernel from CI or substitutes, never under QEMU):
;;;   guix build --system=aarch64-linux -L modules -f systems/rescue.scm
;;;
;;; State (2026-12-04): built (28 MiB); booted in QEMU's virt machine with
;;; the port's kernel: BusyBox init, SSH by key, pro1x-unlock on a disk laid
;;; out as flash.sh's (unlock, btrfs, plain area).  Not yet booted on the phone:
;;; ABL booting the kernel directly, the panel, the keyboard and the USB
;;; gadget are untested.

(define-module (fxtec-pro1x system rescue)
  #:use-module (guix gexp)
  #:use-module (guix modules)
  #:use-module (ice-9 match)
  #:use-module (guix packages)
  #:use-module (gnu packages android)       ; mkbootimg
  #:use-module (gnu packages base)          ; coreutils
  #:use-module (gnu packages bash)          ; bash-minimal
  #:use-module (gnu packages busybox)
  #:use-module (gnu packages compression)   ; gzip
  #:use-module (gnu packages cryptsetup)
  #:use-module (gnu packages gnupg)         ; guile-gcrypt
  #:use-module (gnu packages linux)         ; btrfs-progs, e2fsprogs
  #:use-module (gnu packages rsync)
  #:use-module (gnu packages ssh)           ; dropbear
  #:use-module (fxtec-pro1x packages kernel)
  #:use-module (fxtec-pro1x system common)
  #:export (pro1x-rescue-initramfs
            pro1x-rescue-image))

(define %address "172.16.42.1")
(define %luks-offset (* 512 1024 1024))    ; %pro1x-boot-area-mib (services/fde.scm)

;; Programs linked in /usr/bin, ahead of BusyBox's applets in /bin.
(define %programs
  `(("cryptsetup" ,(file-append cryptsetup-static "/sbin/cryptsetup"))
    ("btrfs" ,(file-append btrfs-progs/static "/bin/btrfs"))
    ("e2fsck" ,(file-append e2fsck/static "/sbin/e2fsck"))
    ("fsck.ext4" ,(file-append e2fsck/static "/sbin/e2fsck"))
    ("mke2fs" ,(file-append e2fsprogs "/sbin/mke2fs"))
    ("mkfs.ext4" ,(file-append e2fsprogs "/sbin/mkfs.ext4"))
    ("resize2fs" ,(file-append e2fsprogs "/sbin/resize2fs"))
    ("tune2fs" ,(file-append e2fsprogs "/sbin/tune2fs"))
    ("debugfs" ,(file-append e2fsprogs "/sbin/debugfs"))
    ("dropbear" ,(file-append dropbear "/sbin/dropbear"))
    ("dropbearkey" ,(file-append dropbear "/bin/dropbearkey"))
    ("dbclient" ,(file-append dropbear "/bin/dbclient"))
    ("rsync" ,(file-append rsync "/bin/rsync"))))

(define %init
  "#!/bin/busybox sh
/bin/busybox --install -s /bin
export PATH=/usr/bin:/bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev
mkdir -p /dev/pts /dev/shm
mount -t devpts devpts /dev/pts
mount -t tmpfs tmpfs /run
mount -t tmpfs tmpfs /tmp
exec /bin/busybox init
")

(define %rc
  "#!/bin/sh
hostname pro1x-rescue
mkdir -p /run/cryptsetup /etc/dropbear /mnt
# btrfs and what it needs: loaded in whatever order works.
for pass in 1 2 3 4 5; do
    for m in /lib/modules/*.ko; do insmod \"$m\" 2>/dev/null; done
done
echo 'pro1x-rescue: shell on tty1, SSH root@172.16.42.1; pro1x-unlock opens the disk' > /dev/kmsg
")

;; The PC's address range on the USB link, as services/usb-network.scm.
(define %usb-net
  (string-append "#!/bin/sh
i=0
while [ $i -lt 60 ] && ! ip link show usb0 >/dev/null 2>&1; do
    sleep 1; i=$((i + 1))
done
ip link set usb0 up
ip addr add " %address "/24 dev usb0 2>/dev/null
touch /run/udhcpd.leases
exec udhcpd -f /etc/udhcpd.conf
"))

(define %udhcpd-conf
  "start 172.16.42.10
end 172.16.42.19
interface usb0
lease_file /run/udhcpd.leases
option subnet 255.255.255.0
")

(define %unlock
  (string-append "#!/bin/sh
# pro1x-unlock: open the encrypted root and mount it at /mnt, the plain boot
# area at /boot (in RAM: nothing is written to the root to mount it).  The layout is scripts/flash.sh's: the plain ext4
# (label guixboot) at the start of userdata, the LUKS2 container 512 MiB in.
set -e
dev=
for u in /sys/class/block/*/uevent; do
    if grep -qx PARTNAME=userdata \"$u\"; then
        d=${u%/uevent}; dev=/dev/${d##*/}
    fi
done
[ -n \"$dev\" ] || { echo 'no userdata partition' >&2; exit 1; }
echo \"userdata: $dev\"
if [ ! -e /dev/mapper/pro1x-crypt ]; then
    blkid \"$dev\" | grep -q 'LABEL=\"guixboot\"' ||
        { echo \"$dev has no plain area (guixboot): not this port's layout\" >&2; exit 1; }
    loop=$(losetup -f)
    losetup -o " (number->string %luks-offset) " \"$loop\" \"$dev\"
    cryptsetup open --tries 3 \"$loop\" pro1x-crypt
fi
mountpoint -q /mnt || mount -o noatime /dev/mapper/pro1x-crypt /mnt
if ! mountpoint -q /boot; then
    loop=$(losetup -f)
    losetup \"$loop\" \"$dev\"
    mount -t ext4 -o noatime \"$loop\" /boot
fi
echo 'Root at /mnt, plain boot area at /boot.'
echo 'Done: sync; umount /boot /mnt; cryptsetup close pro1x-crypt; reboot -f'
"))

(define %profile
  "export PATH=/usr/bin:/bin
export PS1='pro1x-rescue:\\w# '
export HOME=/root
cat /etc/motd
")

(define %motd
  "Pro1x rescue (RAM: nothing is written unless you do it).
  pro1x-unlock    open the encrypted root at /mnt, the boot area at /boot
  reboot -f       leave (or a long power press)
See docs/troubleshoot.md in the fxtec-pro1x-guix repository.
")

(define* (pro1x-rescue-initramfs #:key (authorized-keys '()))
  "Return the rescue's initramfs, a gzipped cpio archive.  AUTHORIZED-KEYS
is a list of public key files root may log in with by SSH; without any,
root logs in with the password 123456."
  (define modules
    ((@@ (gnu system linux-initrd) flat-linux-module-directory)
     linux-pro1x '("btrfs")))

  (define inittab
    (string-append "::sysinit:/etc/rc
tty1::respawn:-/bin/sh
tty2::respawn:-/bin/sh
::respawn:/etc/usb-net
::respawn:/usr/bin/dropbear -F -E -R -p 22"
                   (if (null? authorized-keys) "" " -s -g")
                   "
::ctrlaltdel:/bin/reboot -f
"))

  (define shadow
    (string-append "root:"
                   (if (null? authorized-keys)
                       (crypt "123456" "$6$pro1xrescue")
                       "*")
                   ":1::::::\n"))

  (computed-file
   "pro1x-rescue-initramfs.cpio.gz"
   (with-imported-modules (source-module-closure
                           '((guix build utils)
                             (guix build gremlin)
                             (gnu build linux-initrd)))
    (with-extensions (list guile-gcrypt)    ; for (gnu build linux-initrd)
     #~(begin
         (use-modules (guix build utils)
                      (guix build gremlin)
                      (gnu build linux-initrd)
                      (ice-9 match)
                      (ice-9 rdelim)
                      (srfi srfi-1)
                      (srfi srfi-26))

         (define root "root")
         (define (write-file name text mode)
           (let ((file (string-append root name)))
             (mkdir-p (dirname file))
             (call-with-output-file file (lambda (port) (display text port)))
             (chmod file mode)))

         (for-each (lambda (dir) (mkdir-p (string-append root dir)))
                   '("/bin" "/usr/bin" "/proc" "/sys" "/dev" "/run" "/tmp"
                     "/mnt" "/boot" "/lib/modules" "/root" "/etc"))
         (chmod (string-append root "/root") #o700)

         ;; The programs and the shared libraries they need, at their store
         ;; file names: not their whole closures (glibc's locales, GCC's
         ;; libraries), which made it 240 MiB.
         (define programs
           (cons #$(file-append busybox "/bin/busybox")
                 (list #$@(map cadr %programs))))
         (define (copy-to-root file)
           (let ((target (string-append root file)))
             (unless (file-exists? target)
               (mkdir-p (dirname target))
               (copy-file file target)
               (chmod target #o555))))
         (for-each (lambda (program)
                     (copy-to-root program)
                     (call-with-values
                         (lambda ()
                           (if (elf-file? program)
                               (file-needed/recursive program)
                               (values '() '())))
                       (lambda (found missing)
                         ;; The dynamic linker is not in libc's RUNPATH: it
                         ;; is next to libc.
                         (unless (every (cut string-prefix? "ld-linux" <>)
                                        missing)
                           (error "libraries not found:" program missing))
                         (for-each copy-to-root found)
                         (for-each (lambda (lib)
                                     (when (string=? (basename lib) "libc.so.6")
                                       (copy-to-root
                                        (string-append (dirname lib)
                                                       "/ld-linux-aarch64.so.1"))))
                                   found))))
                   programs)
         (symlink #$(file-append busybox "/bin/busybox")
                  (string-append root "/bin/busybox"))
         (for-each (match-lambda
                     ((name . target)
                      (symlink target (string-append root "/usr/bin/" name))))
                   (list #$@(map (match-lambda
                                   ((name file) #~(cons #$name #$file)))
                                 %programs)))
         (for-each (lambda (ko)
                     (copy-file ko (string-append root "/lib/modules/"
                                                  (basename ko))))
                   (find-files #$modules "\\.ko$"))

         (write-file "/init" #$%init #o755)
         (write-file "/etc/rc" #$%rc #o755)
         (write-file "/etc/usb-net" #$%usb-net #o755)
         (write-file "/usr/bin/pro1x-unlock" #$%unlock #o755)
         (write-file "/etc/inittab" #$inittab #o644)
         (write-file "/etc/udhcpd.conf" #$%udhcpd-conf #o644)
         (write-file "/etc/profile" #$%profile #o644)
         (write-file "/etc/motd" #$%motd #o644)
         (write-file "/etc/passwd" "root:x:0:0:root:/root:/bin/sh\n" #o644)
         (write-file "/etc/group" "root:x:0:\n" #o644)
         (write-file "/etc/shadow" #$shadow #o600)
         (write-file "/etc/shells" "/bin/sh\n/bin/ash\n" #o644)
         #$@(if (null? authorized-keys)
                '()
                (list
                 #~(begin
                     (mkdir-p (string-append root "/root/.ssh"))
                     (chmod (string-append root "/root/.ssh") #o700)
                     (write-file "/root/.ssh/authorized_keys"
                                 (string-concatenate
                                  (map (lambda (key)
                                         (call-with-input-file key read-string))
                                       '#$authorized-keys))
                                 #o600))))

         (with-directory-excursion root
           (write-cpio-archive #$output "."
                               #:gzip #+(file-append gzip "/bin/gzip"))))))))

(define* (pro1x-rescue-image #:key (authorized-keys '()))
  "Return the rescue's Android boot image, for `fastboot boot'."
  (define initramfs
    (pro1x-rescue-initramfs #:authorized-keys authorized-keys))

  (define cmdline
    (string-join (append %pro1x-kernel-arguments
                         '("consoleblank=300"))))

  (computed-file
   "pro1x-rescue.img"
   (with-imported-modules '((guix build utils))
     #~(begin
         (use-modules (guix build utils))
         (setenv "PATH" (string-append #+gzip "/bin:" #+coreutils "/bin"))
         ;; As flash.sh's boot.img: Image.gz with the device tree appended.
         (invoke #+(file-append bash-minimal "/bin/sh") "-c"
                 (string-append
                  "gzip --no-name -9 -c " #$linux-pro1x "/Image > Image.gz && cat Image.gz "
                  #$linux-pro1x "/lib/dtbs/qcom/sm6115-fxtec-pro1x.dtb > kernel"))
         (invoke #+(file-append mkbootimg "/bin/mkbootimg")
                 "--kernel" "kernel"
                 "--ramdisk" #$initramfs
                 "--cmdline" #$cmdline
                 "--pagesize" "4096" "--base" "0x00000000"
                 "--kernel_offset" "0x00008000"
                 "--ramdisk_offset" "0x01000000"
                 "--tags_offset" "0x00000100"
                 "--output" #$output)))))
