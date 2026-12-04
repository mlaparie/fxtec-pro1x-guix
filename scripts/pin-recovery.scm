;;; scripts/pin-recovery.scm — the recovery, pinned in a root file system tree
;;;
;;; Usage, as root (the tree is root's):
;;;   guix repl -- scripts/pin-recovery.scm ROOT ENTRY
;;;
;;; ROOT is a Guix system's root file system, as `guix system init' makes it
;;; (CI's rootfs) or mounted from an image (scripts/flash.sh); ENTRY is a built
;;; systems/recovery.scm, in this host's store.  Copies what ENTRY's closure
;;; adds to ROOT's store, registers it in ROOT's database, then links
;;; ROOT/var/lib/pro1x/recovery.conf to ENTRY with its GC root
;;; (/var/guix/gcroots/pro1x-recovery), as scripts/deploy.sh does on a
;;; running phone.  The phone's pro1x-boot-menu then gives it its menu line.
;;; Items ROOT already has (the system's kernel, initrd, most libraries) are
;;; left alone.
;;;
;;; State: written 2026-12-04; run on a scratch tree on the PC.

(use-modules (guix store)
             (guix store database)
             (guix build store-copy)
             (guix build utils)
             (guix base16)
             (ice-9 match))

(define (replace-symlink target link)
  (when (false-if-exception (lstat link))
    (delete-file link))
  (symlink target link))

(match (command-line)
  ((_ root entry)
   (with-store store
     (let ((items (topologically-sorted store (list entry)))
           (copied 0))
       (call-with-database (store-database-file
                            #:prefix root
                            #:state-directory (string-append root "/var/guix"))
         (lambda (db)
           (for-each
            (lambda (item)
              (unless (valid-path-id db item)
                (let ((info (query-path-info store item))
                      (dest (string-append root item)))
                  ;; Left over from an interrupted copy: not registered.
                  (when (false-if-exception (lstat dest))
                    (for-each make-file-writable
                              (find-files dest (const #t) #:directories? #t))
                    (delete-file-recursively dest))
                  (copy-store-item item root #:deduplicate? #t)
                  (register-valid-path db
                                       #:path item
                                       #:references (path-info-references info)
                                       #:deriver (path-info-deriver info)
                                       #:hash (string-append
                                               "sha256:"
                                               (bytevector->base16-string
                                                (path-info-hash info)))
                                       #:nar-size (path-info-nar-size info))
                  (set! copied (+ copied 1)))))
            items)))
       (mkdir-p (string-append root "/var/lib/pro1x"))
       (mkdir-p (string-append root "/var/guix/gcroots"))
       (replace-symlink entry
                        (string-append root "/var/lib/pro1x/recovery.conf"))
       (replace-symlink "/var/lib/pro1x/recovery.conf"
                        (string-append root "/var/guix/gcroots/pro1x-recovery"))
       (format #t "Recovery pinned in ~a: ~a (~a of ~a store items copied)~%"
               root entry copied (length items)))))
  (_
   (format (current-error-port)
           "usage: guix repl -- scripts/pin-recovery.scm ROOT ENTRY~%")
   (exit 1)))
