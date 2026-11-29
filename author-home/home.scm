;;; ~/.config/guix/home.scm — Guix Home for user on this phone: packages,
;;; fish and the extra profiles.  It is separate from the system.  Apply it
;;; with `guix home reconfigure ~/.config/guix/home.scm' here, or
;;; `scripts/deploy.sh --home' from the PC.

(use-modules (gnu)
             (gnu home services)          ; home-shell-profile-service-type
             (gnu home services shells)   ; home-fish-service-type
             (fxtec-pro1x home))          ; pro1x-home

;; Extra profiles (~/.guix-extra-profiles/NAME/NAME), as on the PC's
;; ~/.bash_profile: loaded from ~/.profile, which the login bash of the Sway
;; and Phosh sessions reads (tuigreet starts them with bash -l), and which
;; fish reads as a login shell (Guix Home's config.fish, through fenv).
(define extra-profiles
  (plain-file "extra-profiles.sh" "\
GUIX_EXTRA_PROFILES=$HOME/.guix-extra-profiles
for i in \"$GUIX_EXTRA_PROFILES\"/*; do
  profile=$i/$(basename \"$i\")
  if [ -f \"$profile\"/etc/profile ]; then
    GUIX_PROFILE=\"$profile\"
    . \"$GUIX_PROFILE\"/etc/profile
  fi
  unset profile
done
"))

;; Guix Home for user: fish (config.fish is Guix Home's; your own settings
;; are in ~/.config/fish/config.local.fish, which it sources, and conf.d/,
;; functions/ as usual), and the extra profiles above.
(define home
  (pro1x-home
   ;; Your packages (instead of guix install, so a reflash keeps them);
   ;; claude-code is from the r0man channel (channels.scm).
   #:packages
   (specifications->packages
    (list "python" "mosh" "vlc" "font-nerd-symbols" "claude-code"
          "gnupg" "pinentry" "password-store" "pass-tomb" "tomb" "fd"
          "remind" "ncurses" "libnotify" "inxi" "neofetch"
          "nyxt" "imv" "macchanger" "rsync" "glances"
          ;; Moonlight host, from the private channel (mlaparie packages
          ;; sunshine); its settings are in ~/.config/sunshine/.
          "sunshine"))
   #:services
   (list (service home-fish-service-type
                  (home-fish-configuration
                   (config
                    (list (plain-file "config-local.fish" "\
test -f ~/.config/fish/config.local.fish
and source ~/.config/fish/config.local.fish
")))))
         ;; The author's scripts (passfzf, remint).
         (simple-service 'scripts-path home-environment-variables-service-type
                         '(("PATH" . "$HOME/.local/bin/scripts:$PATH")))
         (simple-service 'extra-profiles home-shell-profile-service-type
                         (list extra-profiles)))))

home
