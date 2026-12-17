# Configuring

The phone's system is `~/.config/guix/config.scm`, built from the
channels in `~/.config/guix/channels.scm`; your Guix Home (your packages
and home files) is `~/.config/guix/home.scm`, which `config.scm` includes
([home.md](home.md)).  Start from the shipped copies:

```sh
mkdir -p ~/.config/guix
cp /etc/guix/config.scm /etc/guix/channels.scm /etc/guix/home.scm ~/.config/guix/
```

Apply changes with a deploy or a reconfigure ([update.md](update.md)).

## config.scm

It inherits the port's system; the port's fixes come with the channel,
your changes stay here.  Each field (`services`, `packages`, ...) appears
once, so combine changes in one expression:

```scheme
(use-modules (gnu)
             (btv tailscale)                    ; from the tailscale channel
             (fxtec-pro1x services hardware)
             (fxtec-pro1x services keyboard)
             (fxtec-pro1x system mobile))

(define base (pro1x-mobile-operating-system))

(operating-system
  (inherit base)
  (timezone "Europe/Paris")
  (packages (cons tailscale (operating-system-packages base)))
  (services
   (cons (service tailscale-service-type)
         (modify-services (operating-system-user-services base)
           (pro1x-keyboard-service-type
            config => (pro1x-keyboard-configuration
                       (inherit config) (backlight-timeout 120)))
           (pro1x-hardware-service-type
            config => (pro1x-hardware-configuration
                       (inherit config) (dim-after 90) (dim-level 20)))))))
```

## Port options

The starting `config.scm` lists these, commented with their defaults.

| field | default | |
|---|---|---|
| keyboard `backlight-timeout` | `60` | seconds without a key before the keyboard light goes off; `#f` never |
| keyboard `xkb-layout`, `xkb-variant`, `xkb-options` | `"us"`, `"intl"`, `"compose:caps"` | the hardware keyboard's XKB layout, in Sway (`/etc/sway/config.d/pro1x-keyboard.conf`) and Phosh (the default of `org.gnome.desktop.input-sources`); quick actions' Keymap names it, and its figure is drawn for `us` and `us intl`.  Takes effect at the next login.  Quick actions' "On-screen keyboard layout" changes only the on-screen keyboard in Sway; in Phosh, phoc reads the same setting, so it changes the hardware keyboard too, until changed back |
| keyboard `cedilla?` | `#f` | `'` then `c` types `ç` instead of `ć` (the dead `'` of `us intl` and similar layouts, and Compose `'` `c`); Compose `´` `c` still gives `ć`.  The session links `~/.XCompose` to `/etc/pro1x/XCompose` at login, unless you have your own `~/.XCompose` or `~/.config/XCompose` (it can `include "/etc/pro1x/XCompose"`); GTK, Qt, foot and other apps follow at the next login |
| hardware `dim-after` | `150` | idle seconds before the panel dims; `#f` never |
| hardware `dim-level` | `20` | dim level, % of maximum |
| hardware `blank-after` | `180` | idle seconds before the panel turns off |
| hardware `lock-after` | `120` | seconds after blanking before locking; `#f` never |
| hardware `double-tap-wake?` | `#t` | double tap on the touchscreen wakes the panel |
| hardware `keyboard-haptics?` | `#t` | a short vibration per on-screen key |
| hardware `vibration-level` | `105` | the vibration motor's strength, 1-127 (stock 59); every vibration, the motor warms more when higher |
| hardware `keyboard-languages` | `'()` | word completion dictionaries besides English: `'("fr")`, any of `"fr"` `"de"` `"it"`; quick actions chooses which to combine, or off |
| hardware `keyboard-layouts` | `'("us")` | on-screen keyboard layouts, independent of the dictionaries; chosen in quick actions or with the keyboard's layout key |
| hardware `browser-fit?` | `#t` | at each Sway login, fit Firefox-family browsers to portrait, with a mobile user agent there (see below) |
| hardware `lock-keyboard` | `'dark` | the Sway lock screen's keyboard, `'dark` or `'light` |
| hardware `notification-leds` | blue messages, purple missed calls, white bell | list of `(EVENT COLOUR)` or `(EVENT COLOUR PERIOD-MS)`; colours `"red"` … or `"#RRGGBB"` |
| hardware `charging-led`, `charged-led` | `"#FFA000"`, `"#00FF00"` | breathing while charging, steady when full or held; `#f` off |
| hardware `low-battery-led`, `low-battery-level` | `"#FF4000"`, `15` | a short blip every 4 s at or below that % |
| hardware `charge-limit`, `charge-resume` | `85`, `80` | stop charging at 85%, charge again at 80%; `#f` charges to full.  Quick actions (Charge limit line) override it until the next reboot, marked "(until reboot)" |
| hardware `charging-awake?` | `#t` | stay awake while charging, so the limit is seen in time (Linux 7.3); `#f` lets it sleep |
| hardware `auto-sleep` | `#f` | minutes locked before suspending (Sway); `#f` never.  Quick actions (Auto-sleep line) override it until the next reboot |
| hardware `swap-size` | `"8G"` | a swap file of this size, `/swap/swapfile` (a btrfs subvolume of its own, outside the home snapshots), made at the next boot: room for idle memory; `#f` none (a file already made stays until removed by hand) |
| hardware `sleep-led` | `'("#00FFFF" 1)` | the LED while suspended, steady: `(COLOUR LEVEL)`, level 0-255; `#f` none |
| hardware `torch-timeout` | `60` | seconds before a torch left on is switched off; `#f` never |
| hardware `wake-on` | `'(calls sms)` | what may wake the phone from suspend besides its keys and alarms: `'calls`, `'sms` (Chatty's text messages); internet chats cannot (the network is not a wake source) |
| hardware `usb-runtime-pm?` | `#t` | let the USB controller runtime-suspend when unplugged, so its supplies switch off in suspend (moWerk: 29-32 mA instead of 40-42); `#f` keeps it on |
| hardware `bt-auto-off` | `#f` | turn Bluetooth off after this many minutes with no connected devices; `#f` never.  Quick actions (Bluetooth > auto-off) overrides it until the next reboot |
| hardware `cpu-mode` | `'auto` | the CPU's energy mode: `'auto` (balanced; battery while the screen is off or the battery is at 20 % or less), `'battery` (schedutil, capped at 1.31/1.40 GHz), `'balanced` (schedutil, dynamic), `'performance` (top frequency).  Quick actions (CPU mode line) override it until the next reboot, marked "(until reboot)" |
| hardware `shake-torch?` | `#t` | shaking the phone twice runs `shake-action`, locked or not |
| hardware `shake-action` | `'torch` | `'torch` toggles the torch; a string is a shell command, run in Sway (over the lock screen for `lock-screen-apps`) |
| hardware `portrait-apps` | Calls, Snapshot | app_ids (`swaymsg -t get_tree`) that turn the panel to portrait while focused (Sway) |
| hardware `landscape-apps` | none | the same, landscape |
| hardware `sensor-apps` | `'("org.pro1x.Camera")` | apps that turn with the phone while focused (the accelerometer with the keyboard closed, landscape with it out), whatever the rotation mode set in quick actions |
| hardware `fullscreen-apps` | Calls, Camera, Snapshot | app_ids made fullscreen when they open (Sway) |
| hardware `lock-screen-apps` | Calls, Camera | app_ids allowed to open over the lock screen: an incoming call, the camera button's triple press, `shake-action`; the session unlocks for them and locks again when they lose the focus |
| hardware `camera-triple-press` | `"pro1x-camera-open"` | shell command for a triple press of the camera button (default: the camera; not while the proximity sensor reads near); a press in the camera app (or Snapshot) takes a picture, a single press elsewhere is a left click where the pointer is (a right click with Fn held); held, the touchscreen is a touchpad moving the pointer, and with Super held too a window drag |
| hardware `display-top-gap`, `display-bottom-gap` | `0` | rows blacked out, touch adjusted |
| hardware `serial-enable?` | `#f` | USB serial rescue console |

Hibernation is not offered: the image is saved and restored, but the
session does not survive the restore yet (branch `dev-hibernate`,
`docs/hibernation.md` there).

`blank-after` and `lock-after` are the defaults of the GSettings keys that
GNOME Settings (blank) and Phosh Mobile Settings ("Automatic screen lock
delay") show and change; a value set there wins, in Phosh and in Sway.
Light or dark apps are not a config.scm setting: Phosh's dark style (Quick
Settings, or GNOME Settings, Appearance) sets it, and Sway's apps follow.

Keyboard: `pro1x-keyboard-configuration` in `(fxtec-pro1x services
keyboard)`; hardware: `pro1x-hardware-configuration` in `(fxtec-pro1x
services hardware)`.

Waydroid: `waydroid-configuration` in `(fxtec-pro1x services waydroid)`.

| field | default | |
|---|---|---|
| `autostart?` | `#f` | start Android at login (Sway and Phosh), once its image is downloaded; with "Sleep when unused" on in quick actions it freezes after its screen timeout while none of its apps is shown |
| `gpu-multisample?` | `#f` | Multisampling (MSAA) offered to Android's apps through the GPU's cheap path (`GL_EXT_multisampled_render_to_texture`).  Hidden by default: the Adreno 610 has 132 KB of tile memory, a multisampled pass is cut into hundreds of tiles, and 3D apps using it take seconds a frame (the Tesla app's car took up to 11 s); without it they draw at 60 Hz, with aliased edges |
| `gpu-tiling?` | `#t` | Mesa's tiled rendering in Android (its default), or `#f` untiled (`FD_MESA_DEBUG=sysmem`) for all of Android.  Multisampled passes then draw nothing, and some launcher icons were not drawn either; rarely useful now that `gpu-multisample?` is off |
| `untiled-apps` | `'()` | Apps (package names, e.g. `'("com.example.app")`) rendered untiled while the rest of Android stays tiled; such an app starts a little slower |
| `memory-limit` | `#f` | Android's memory limit, e.g. `"3G"`: above it Android is slowed and its memory reclaimed, its processes killed only 25% above (`#f`: none) |
| `cpu-cores` | `#f` | The cores Android may use: the first N, 1-4 being the slower ones (`4` keeps the fast cores for the phone; `#f`: all) |
| `cpu-priority` | `'normal` | Android's CPU priority against the phone's own processes: `'normal`, `'low` or `'lowest`.  The kernel has no CPU time quota per group, and the GPU cannot be limited.  Quick actions' Waydroid menu changes these three until reboot |
| `user` | `"user"` | whose Waydroid it is, for the shared folders |
| `storage-view` | `"/mnt/waydroid"` | Android's internal storage seen from the phone, every file owned by `user` (bindfs); `#f` not shown |
| `shared-folders` | Documents, Downloads, Music, Pictures, Videos, `/tmp` | the phone's folders shown in Android's storage as Documents, Download, Music, Pictures, Movies and tmp: `(SOURCE . TARGET)` pairs, SOURCE in the user's home or absolute; both sides can write (owners mapped by bindfs).  Mounted at boot once Android has been set up and started once |

`(delete waydroid-service-type)` in `modify-services` leaves it out;
a downloaded Android image stays in `/var/lib/waydroid` until removed by
hand.  Its settings (one window per app, sleep when unused) are Android's,
in the Waydroid menu of quick actions.

Android profiles (the Waydroid menu's "Android profiles"): once the first
profile is made, `/var/lib/waydroid` and the user's
`~/.local/share/waydroid/data` are symlinks to the active profile's
directories, `/var/lib/waydroid-profiles/ID/work` and
`~/.local/share/waydroid/profiles/ID/data`.  Deleting a profile from the
menu removes both.  A profile keeps its image's identity; one given
another (`pro1x-waydroid-admin profile add lineage-18.1-gapps
redfin11`) has it in its `work/overlay/system/build.prop`, `work/overlay/vendor/build.prop` and
the `[properties]` of its `work/waydroid.cfg` (`pro1x-waydroid-admin`
documents it).

Wi-Fi positioning: `pro1x-geoclue-configuration` in `(fxtec-pro1x services geoclue)`.

| field | default | |
|---|---|---|
| `url` | `"https://api.beacondb.net/v1/geolocate"` | where GeoClue sends the Wi-Fi networks seen for a position, only while quick actions' "Wi-Fi positioning" is on (off by default) and Android has no GPS fix.  GeoClue's other sources (modem GPS, cell towers) are off |

Camera: `pro1x-camera-configuration` in `(fxtec-pro1x services camera)`.

| field | default | |
|---|---|---|
| `jpeg-quality` | `98` | the camera app's JPEG quality, 1 to 100 |
| `standby?` | `#t` | keep the camera app in the background after login and once closed, for a quicker start (1.0 s instead of 2.8 s); meanwhile it has no window, the camera is closed and no sensor or timer runs (no CPU, about 60 MB of memory) |

Root SSH: deploys keep the PC's key in root's keys whatever this file
says; `#:root-ssh-keys` matters only for root SSH after an on-phone
reconfigure.

## Files outside config.scm

The port's Sway, bar and foot settings follow each deploy; your files add
to them, and a later setting wins:

| file | |
|---|---|
| `~/.config/sway/config` | includes the port's `/etc/sway/pro1x.d/desktop.conf`, then your lines; a `bindsym` for a key the port binds replaces it |
| `~/.config/foot/foot.ini` | includes the port's foot settings, then yours |
| `~/.config/i3status-rust/` | none by default: the bar uses the port's blocks; `config.toml` (landscape) or `portrait.toml` here replaces them (copy from `/run/current-system/profile/share/pro1x-sway/`) |
| `~/.config/phoc/phoc.ini` | Phosh's scale (copy `/etc/phoc.ini`, set `scale=`); Phosh does not save the one picked in Settings |

Accounts made before 2026-10-31 have full copies instead: replace
`~/.config/sway/config` and `foot.ini` with the files in
`/run/current-system/profile/share/pro1x-sway/` (`config`, `foot-user.ini`)
and remove `~/.config/i3status-rust/config.toml` to follow the port.

GNOME Settings choices live in dconf and survive updates.

At each Sway login `pro1x-browser-fit` adds to every LibreWolf, IceCat and
Firefox profile: width rules in `chrome/userChrome.css`, a few lines in
`user.js`, and the portrait user agent extension (Mozilla-signed; source in
`device/browser/portrait-ua`).  Hardware `browser-fit? #f` stops that; what it
added stays until you remove it from the profile (the block, the lines, and
`extensions/pro1x-portrait-ua@fxtec.xpi`).

## channels.scm

guix, nonguix and fxtec-pro1x.  **guix and nonguix are pinned** to the
tested commits: no substitute server builds this channel's packages, so
other commits mean building the kernel and Phosh yourself, for hours.

Add channels to the list, e.g. Tailscale:

```scheme
(channel
 (name 'tailscale)
 (url "https://github.com/umanwizard/guix-tailscale")
 (branch "main")
 (introduction
  (make-channel-introduction
   "52e82318f282c555757ef077d93a685fda97565d"
   (openpgp-fingerprint
    "9E53 FC33 B832 8C74 5E7B  31F7 0226 C10D 7877 B741"))))
```

Then, after the next update, `sudo tailscale up` once.
