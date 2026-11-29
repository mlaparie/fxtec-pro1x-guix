;;; ~/.config/guix/channels.scm — the channels this phone follows.
;;; Started from /etc/guix/channels.scm (written by the fxtec-pro1x channel),
;;; with Tailscale added.  scripts/deploy.sh on the PC builds with these.
;;;
;;; guix and nonguix are pinned to the commits the port is built and tested
;;; with.  No substitute server builds this port's packages yet: with other
;;; guix or nonguix commits, `guix pull' followed by a reconfigure would
;;; make the phone build the kernel, Phosh and much of their dependencies
;;; itself, which takes hours.  The pins move with the port's releases; if
;;; you remove them, expect long builds on the phone.

(list (channel
       (name 'guix)
       (url "https://git.guix.gnu.org/guix.git")
       (branch "master")
       (commit "8b96d76752be5bfe4ce87e32a53afa919d365fd0")
       (introduction
        (make-channel-introduction
         "9edb3f66fd807b096b48283debdcddccfea34bad"
         (openpgp-fingerprint
          "BBB0 2DDF 2CEA F6A8 0D1D  E643 A2A0 6DF2 A33A 54FA"))))
      (channel
       (name 'nonguix)
       (url "https://gitlab.com/nonguix/nonguix")
       (branch "master")
       (commit "c241d19ff840dc75556f722b231760d119b6adea")
       (introduction
        (make-channel-introduction
         "897c1a470da759236cc11798f4e0a5f7d4d59fbc"
         (openpgp-fingerprint
          "2A39 3FFF 68F4 EF7A 3D29  12AF 6F51 20A0 22FB B2D5"))))
      ;; Tailscale (umanwizard), pinned to the commit the PC uses.
      (channel
       (name 'tailscale)
       (url "https://github.com/umanwizard/guix-tailscale")
       (branch "main")
       (commit "eac06962d453e6ea9bd59ed1eee18ee77ab104ca")
       (introduction
        (make-channel-introduction
         "52e82318f282c555757ef077d93a685fda97565d"
         (openpgp-fingerprint
          "9E53 FC33 B832 8C74 5E7B  31F7 0226 C10D 7877 B741"))))
      ;; r0man (claude-code and more), pinned to the commit the PC uses.
      (channel
       (name 'r0man)
       (url "https://github.com/r0man/guix-channel")
       (branch "main")
       (commit "2b695c3fbdb064034146566b40c3b44b055eb94f")
       (introduction
        (make-channel-introduction
         "8eb7a76af9b51b80f5c01f18639e6360833fc377"
         (openpgp-fingerprint
          "D226 A339 D8DF 4481 5DDE  0CA0 3DDA 5252 7D2A C199"))))
      ;; guix-emacs (garrgravarr): MELPA and ELPA packages, for the author's
      ;; Emacs manifest; pinned to the commit the PC uses (2026-11-06).
      (channel
       (name 'emacs)
       (url "https://github.com/garrgravarr/guix-emacs")
       (branch "master")
       (commit "bdf7025b5723f75c4f86f7c9f13e9d80a1b0fa4f")
       (introduction
        (make-channel-introduction
         "d676ef5f94d2c1bd32f11f084d47dcb1a180fdd4"
         (openpgp-fingerprint
          "2DDF 9601 2828 6172 F10C  51A4 E80D 3600 684C 71BA"))))
      ;; sijo (nyxt 4 and more), pinned to the commit the PC uses.
      (channel
       (name 'sijo)
       (url "https://git.sr.ht/~simendsjo/dotfiles")
       (branch "main")
       (commit "d9ec7a67c97da1ca7619563996bbca1e5679c292")
       (introduction
        (make-channel-introduction
         "c352f7331b1722b2ffb964572c7f7fbec585bd2f"
         (openpgp-fingerprint
          "B0F2 D6C5 2936 95FD 57B5  D255 77BC 6345 B65D 6CFB"))))
      ;; Author's private channel (Nyxt for aarch64); follows its branch.
      (channel
       (name 'mlaparie-guix-private-channel)
       (url "https://git.sr.ht/~mlaparie/guix-private-channel"))
      (channel
       (name 'fxtec-pro1x)
       (url "https://git.sr.ht/~mlaparie/fxtec-pro1x-guix")
       (branch "main")))
