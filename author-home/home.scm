;;; ~/.config/guix/home.scm — Guix Home for user on this phone: packages,
;;; fish and the extra profiles.  It is separate from the system.  Apply it
;;; with `guix home reconfigure ~/.config/guix/home.scm' here, or
;;; `scripts/deploy.sh --home' from the PC.

(use-modules (gnu)
             (gnu home services)          ; home-shell-profile-service-type
             (gnu home services shells)   ; home-fish-service-type
             (guix gexp)
             (gnu packages game-development) ; love
             (fxtec-pro1x home)           ; pro1x-home, foreign-package
             (fxtec-pro1x packages steam) ; steam-pro1x(-launcher)
             (fxtec-pro1x packages steam-arm)); steam-arm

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

;; The Blackthorn flatpak with this phone's settings, as its own desktop ID
;; in ~/.local/share/applications, so it replaces the flatpak's entry:
;;   TU_DEBUG=noconform  turnip on the Adreno 610 offers Vulkan 1.3 (multiview
;;                       emulated), so the flatpak uses DXVK: 14.4 fps in the
;;                       world, about 6 with wined3d (2026-12-01)
;;   --box64-fast        Box64's faster translation; it can hang the game
;;                       while it loads.  Releases before it ignore it.
;;   --scale 0.65        the launcher window fits the screen.
;; The same command is the fish alias blackthorn.
(define blackthorn-desktop
  (plain-file "blackthorn.desktop" "\
[Desktop Entry]
Name=Blackthorn Launcher
Comment=Launcher for the Blackthorn Dark Age of Camelot server
Exec=/run/current-system/profile/bin/flatpak run --branch=master --arch=aarch64 --env=TU_DEBUG=noconform --command=blackthorn-launcher com.blackthorn.daoc.Launcher --box64-fast --scale 0.65
Icon=com.blackthorn.daoc.Launcher
Type=Application
Categories=Game;
StartupWMClass=blackthorn-launcher
"))

;; Steam on the GPU through the port's launcher (pro1x-steam: steam-pro1x,
;; lighter FEX and window settings, FEX tuned per game by itself; its log:
;; pro1x-steam --report).  After a Steam update in Guix, its container is
;; built once with QEMU: sudo x86-emulator qemu, start Steam, then sudo
;; x86-emulator fex.
(define steam
  (program-file "steam"
                #~(begin
                    (setenv "PRO1X_STEAM_CLIENT"
                            #$(file-append (foreign-package steam-pro1x "x86_64-linux")
                                           "/bin/steam"))
                    (apply execl #$(file-append steam-pro1x-launcher
                                                "/bin/pro1x-steam")
                           "pro1x-steam" (cdr (command-line))))))

;; Balatro, bought on Steam, runs natively: its Balatro.exe is LÖVE plus a
;; zip of the game, which Guix's LÖVE (ARM64) runs directly, without Steam
;; (no achievements or cloud saves; saves in ~/.local/share/love/).  Very
;; playable on this phone, unlike under Hangover (2026-12-02).
(define balatro
  (program-file "balatro"
                #~(execl #$(file-append love "/bin/love") "love"
                         "/home/user/.local/share/guix-sandbox-home/.local/share/Steam/steamapps/common/Balatro/Balatro.exe")))

(define balatro-desktop
  (mixed-text-file "balatro.desktop" "\
[Desktop Entry]
Name=Balatro
Comment=Balatro from Steam, on native LÖVE
Exec=" balatro "
Type=Application
Categories=Game;
"))

(define steam-desktop
  (mixed-text-file "steam.desktop" "\
[Desktop Entry]
Name=Steam
Comment=Steam on the Adreno GPU, through FEX
Exec=" steam " %U
Icon=steam
Type=Application
Categories=Game;
"))

;; Valve's ARM64 Steam client (steam-arm), beside the x86 Steam above: its
;; own data in ~/.local/share/guix-sandbox-home-arm64, LSE atomics emulated
;; (LSE-Emu), x86 Linux games through Valve's FEX, Windows games through
;; Proton (ARM64) or Hangover.  It starts in the session directly.
;; Options (in the Exec line below, or for the alias):
;;   steam-arm --nested           in a Sway window of its own, so that a
;;                                client crash cannot end the session
;;                                (STEAM_ARM_NESTED=1 does the same)
;;   STEAM_ARM_CEF_SANDBOX=1      keep CEF's sandbox (default: off, since
;;                                LSE-Emu cannot patch inside it: slower)
;;   LSE_EMU_STATS=1 LSE_EMU_LOG=/home/user/lse_emu.log
;;                                LSE-Emu's trap counts (log in the
;;                                sandbox home)
(define steam-arm-desktop
  (mixed-text-file "steam-arm.desktop" "\
[Desktop Entry]
Name=Steam (ARM)
Comment=Valve's ARM64 Steam client
Exec=" steam-arm "/bin/steam-arm %U
Icon=steam
Type=Application
Categories=Game;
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
          "nyxt" "imv" "macchanger" "glances"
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
")
                          (plain-file "blackthorn.fish"
                                      "alias blackthorn '/run/current-system/profile/bin/flatpak run --branch=master --arch=aarch64 --env=TU_DEBUG=noconform --command=blackthorn-launcher com.blackthorn.daoc.Launcher --box64-fast --scale 0.65'\n")
                          (mixed-text-file "balatro.fish"
                                           "alias balatro '" balatro "'\n")
                          (mixed-text-file "steam.fish"
                                           "alias steam '" steam "'\n")
                          (mixed-text-file "steam-arm.fish"
                                           "alias steam-arm '" steam-arm
                                           "/bin/steam-arm'\n")))))
         ;; The author's scripts (passfzf, remint).
         (simple-service 'scripts-path home-environment-variables-service-type
                         '(("PATH" . "$HOME/.local/bin/scripts:$PATH")))
         (simple-service 'blackthorn home-xdg-data-files-service-type
                         `(("applications/com.blackthorn.daoc.Launcher.desktop"
                            ,blackthorn-desktop)
                           ("applications/steam.desktop" ,steam-desktop)
                           ("applications/steam-arm.desktop" ,steam-arm-desktop)
                           ("applications/balatro.desktop" ,balatro-desktop)))
         (simple-service 'extra-profiles home-shell-profile-service-type
                         (list extra-profiles)))))

home
