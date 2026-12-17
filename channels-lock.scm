;;; channels-lock.scm — pinned channel commits for reproducible builds
;;;
;;; Use with:
;;;   guix pull -C channels-lock.scm
;;;   guix system -C channels-lock.scm reconfigure systems/mobile.scm
;;;
;;; guix and nonguix: the commits this port is built and tested with (same
;;; as channels-ci.scm).  fxtec-pro1x: main until the first release.
;;;
;;; Regenerate with:
;;;   guix describe --format=channels > channels-lock.scm
;;;   (keep only guix, nonguix, and fxtec-pro1x entries)

(list
 (channel
  (name 'guix)
  (url "https://codeberg.org/guix/guix.git")
  (branch "master")
  (commit "e4e90c36a35db1b97e4fdf9b8558d769ad0166e8")
  (introduction
   (make-channel-introduction
    "9edb3f66fd807b096b48283debdcddccfea34bad"
    (openpgp-fingerprint
     "BBB0 2DDF 2CEA F6A8 0D1D  E643 A2A0 6DF2 A33A 54FA"))))

 (channel
  (name 'nonguix)
  (url "https://gitlab.com/nonguix/nonguix")
  (branch "master")
  (commit "3e901b2ec7407ec88bd2b5f19e1a7be5623b2715")
  (introduction
   (make-channel-introduction
    "897c1a470da759236cc11798f4e0a5f7d4d59fbc"
    (openpgp-fingerprint
     "2A39 3FFF 68F4 EF7A 3D29  12AF 6F51 20A0 22FB B2D5"))))

 (channel
  (name 'fxtec-pro1x)
  (url "https://git.sr.ht/~mlaparie/fxtec-pro1x-guix")
  (branch "main")))  ; pinned to the release tag once 0.1.0 is released
