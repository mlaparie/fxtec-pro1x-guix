# GNU Guix System on the F(x)tec Pro¹x

Near-mainline Linux, U-Boot and GNU Guix System (Shepherd, no systemd).
No Android, vendor kernel or Halium; nonfree parts are firmware only.
Work in progress.

## Sessions

Picked at the text login (tuigreet, remembers user and session):

- **Sway**: keyboard-first desktop, made for the phone (below).
- **Phosh**: phone shell (GNOME Settings, Calls, Chatty, Snapshot).
- **Sxmo on Sway**: starts; needs superd, not packaged yet.

## Works (2026-12-12, Linux 7.3)

Display, touch, GPU; keyboard, Fn layer, backlight; Wi-Fi; Bluetooth
(audio too); USB SSH; speaker, earpiece, microphones; both cameras
(early); accelerometer, proximity, light sensor, gyroscope; GPS;
fingerprint reader; NFC (reading badges); battery and charge limit;
suspend; SIM, SMS, MMS, calls (earpiece and speaker; VoLTE both ways on
4G), mobile data (3G, 4G); vibration; Tailscale; full-disk encryption.
The full table: [README](../README.md#what-works).

## Phone comforts

- Double tap or Esc wakes the screen; not while in a pocket
  (proximity sensor).
- Screen off and touch disabled near the face during calls (Sway).
- Portrait with the keyboard closed, landscape with it out; optional
  auto-rotation that ignores quick tilts.
- On-screen keyboard (stevia): in Sway by hand (bottom swipe, quick actions),
  hidden when the keyboard slides out; in Phosh when a text field needs it
  with the keyboard closed; a bar of shortcut keys above the first row on
  every layout (Super, Ctrl, arrows…); a short vibration per key (config.scm).
- Word completion on the on-screen keyboard: English, plus French, German or
  Italian if added in config.scm.  Quick actions turns it off or combines the
  dictionaries you tick, whatever the layout; layouts are separate
  (keyboard-layouts).
- LibreWolf, IceCat and Firefox fit portrait: narrower window, and our signed
  extension sends a mobile user agent in portrait only, so sites offer their
  mobile layout.  It makes the browser stand out in portrait next to
  resistFingerprinting.
- Dim, blank and lock after idle (150 s, 180 s, +2 min; config.scm).
- Light or dark apps and shell from Phosh's dark style, in Phosh and Sway.
- Charge limit (85/80 %) set in config.scm; quick actions override it until reboot.
- Plugging a charger vibrates once when it charges, twice when the charge limit
  holds it off (awake, panel on or off; Sway and Phosh).
- Power use (quick actions): its line shows whether the phone charges and
  the draw over the last 10 min and since the last charge, coloured green,
  plain or orange by level.  A logger (one bash process, no command per
  line) notes the battery, the screen and the CPU load for days, or for a
  timed run; reports of any period give the average draw ± its deviation,
  %/h and hours left, and rank the processes by CPU time and the estimated
  battery users (screen, CPU by process, the rest, from a fit over the
  log); plots draw any of its columns as coloured curves, live or over a
  period.  Measure now samples 10 s to 2 min by process and part: CPU,
  GPU, display, radios, DSPs, interrupts, wakeups, D-Bus callers.
- Notification LED: blue for messages, purple for missed calls, white
  for the terminal bell (config.scm); breathing yellow
  while charging, green when full or held, red blip on low battery.
- Keyboard backlight only while slid out, off after 60 s idle.
- Keymap help (quick actions): the keyboard's layers, the Shift or Fn one
  shown while that key is held; Sway's key bindings, filtered as you type.
- Speaker pops at login removed.
- Wi-Fi, mobile data and rotation settings kept across reboots;
  keep-screen-on (caffeine) is not.

## Sway on the phone

- Edge swipes: top, quick actions; bottom, on-screen keyboard; right,
  app launcher; left, window switcher.  Same swipe again closes.  Up from
  the bottom and back out, or two fingers down out the bottom edge, closes
  the focused window.
- Super held from the touchscreen (keyboard slid in): both edges swiped in
  at once, then a key on the on-screen keyboard acts as Super+key, so the
  Super bindings work without the keyboard.  Being tested.
- Named workspaces: Ctrl+Super+o asks a name; the window switcher lists them
  while they hold a window.
- Quick actions (Super+q): toggles with Left/Right, battery, network
  details (2G/3G/4G), mobile data modes and roaming, SIM PIN entry,
  notifications with a preview, camera, lock, charge limit, word completion,
  keyboard layout; Right on Wi-Fi or Bluetooth opens a picker (nmcli-fzf,
  bluetuith).  The Wi-Fi picker marks the networks that connect by
  themselves (AUTO column, C-a toggles; a new network does not) and keeps
  connecting after you leave it, with a notification for the result.  A
  change shows on its line at once, and "failed" in red if it did not
  work.  "Edit this list" (or Ctrl-E) shows, hides and reorders its
  lines, kept in ~/.config/pro1x/quick-actions.
- App launcher (Super+m): after the app, the workspace to open it on, the
  current one first, so Enter or power twice opens it here.
- The bottom swipe keeps the focused window focused.
- Status bar: the full list in landscape, the essentials in portrait;
  Super+b hides it.
- Lock with Ctrl+Super+l or both volume keys together.
- Power key: short press screen off/on, held a power menu (power off,
  reboot, lock, suspend…).  In the menus (quick actions, launcher, window
  switcher, power), the volume keys move and the power key confirms, with
  the keyboard closed.
- Lock screen (gtklock): clock, GNU Guix banner, battery and CPU mode, unread
  notifications per app; an on-screen keyboard while the keyboard is closed
  (numpad in landscape), dark or light in config.scm.  It redraws itself when
  the phone turns.
- Notifications briefly light a dark screen, dimly.
- An app allowed over the lock screen (a call, an alarm, the camera button's
  triple press) really unlocks the session behind it: bindings, keyboards,
  pointers, menus and gestures stay off meanwhile, and the phone locks again
  when it closes or loses the focus.
- Fingerprint unlock: a finger on the sensor unlocks gtklock.  The sensor is
  read only while the lock screen is up and the panel lit, so touches at other
  times do nothing.  Quick actions' Fingerprints enrols (14 touches: cover the
  whole sensor, shift the finger a little between touches), renames and
  removes fingers.  In Phosh, the lock screen unlocks by finger too, and
  GNOME Settings (Users, Fingerprint Login) enrols and removes fingers.
- NFC: quick actions' NFC line turns the radio on or off (Left) and opens
  the wallet, which reads a badge held to the phone, shows its type and
  UID and saves it.  Replay (the phone answers a reader with a saved
  badge's UID) is experimental: the chip engages, no reader seen accepting
  it yet.  Badges with a crypto challenge (DESFire, MIFARE Classic) or on
  125 kHz cannot be replayed.
- Android apps with Waydroid: quick actions' Waydroid downloads the image
  (with or without Google Play), starts, freezes, resumes and stops Android,
  opens, installs and removes its apps, and switches between one window and
  a window per app.  config.scm's `autostart?` starts it at login.
  Files added to the shared folders show in Android at once.
- Position for Android apps: the modem's GPS fix, through Android's test
  providers; indoors the last fix, its accuracy widening with its age.
  Quick actions' Location: on (always), on (Waydroid running), or off;
  A-GPS orbits; "Wi-Fi positioning" (off by default) adds GeoClue's
  position from the Wi-Fi networks around (BeaconDB) while there is no
  fix, and sends those networks to BeaconDB while on.  Satellite shows the
  sky and the fix.
- Waydroid's menu also mutes Android's notifications (kept across
  reboots): none shows, wakes the screen or lights the LED.
- Android, frozen when unused, resumes by itself on a trigger chosen in
  Waydroid's "Auto-wake triggers" list (also in quick actions' Bluetooth list): a
  Wi-Fi network in range or connected, a charger, or a paired Bluetooth
  device seen nearby or connected (e.g. a car's phone key; untested near
  a car).  Classic Bluetooth devices are paged every 3 min (then 6 and 10
  while absent), and not while Wi-Fi carries more than 1 Mbit/s (the
  list's "Pause BT checks" line: off, 1 or 5); no Bluetooth checks while
  Android runs or with no Bluetooth trigger.
- Bluetooth devices only heard, never paired (Android's scans heard 1600)
  are forgotten hourly once there are more than 200, so bluetoothctl and
  the device lists stay fast.
- Android profiles: several Androids side by side, each with its own image,
  apps and data, one running at a time.  Waydroid's menu, "Android
  profiles": switch (Android stops, the other starts; nothing is lost
  either side), "Add an Android image…" (picking an image downloads it
  in the background, resumed if interrupted, checks it against the OTA
  server's SHA-256 and makes the profile, progress shown), or
  delete one (asked twice, never the one in use; its images and data go).
  The first time, the Android already there becomes the profile "Android
  13", its data moved, not copied.  Known sets: LineageOS 20 with Google
  Play (the usual image; Bluetooth and GPS for Android apps work with it)
  and LineageOS 18.1 (Android 11) with Google Play, pinned, with the
  image's own identity.  Tested on the phone on 2026-12-04: the Android 13
  profile kept its apps and data, and its Bluetooth and GPS; the Android
  11 profile boots.
- Banking apps and Play Integrity (experimental).  Boursorama reads two
  things from Play Integrity: a Play licence (the app installed by the
  Play Store, under genuine Google Play services with a Google account;
  microG cannot give it) and a device verdict, for which it accepts the
  BASIC level.  On Android 13 and later, Google has required hardware key
  attestation even for BASIC since May 2025, which a container cannot
  give: the usual image fails all three levels, and the root and keybox
  tools tried on 2026-11-27 (Magisk, ReZygisk, Play Integrity Fork,
  Tricky Store OSS) did not change that (details in TODO.org and
  `rag-notes/guix.json`).  On Android 11 BASIC needs only a certified
  device identity, hence the Android 11 profile above.  Measured on
  2026-12-05 and 12-06 with a Google account, the device registered and
  Play Integrity Fork loaded: every verdict stayed UNEVALUATED, so the
  bank's app does not run there either; not confirmed either way.
  Android 11 also froze the phone while its logd read the kernel log;
  ro.logd.kernel=false is the fix (2026-12-07), not yet retested, so it
  may still be unstable.
- x86 and x86-64 Linux programs through FEX (experimental): with
  config.scm's `pro1x-fex-binfmt-service-type`, the kernel hands x86
  programs to FEX, so `./program` runs as if native.  Programs with
  libraries need an x86 root file system (`FEXRootFSFetcher`, once per
  user) or a runtime that brings them; x86-64 Electron and Chromium
  programs run (2026-11-29).  Guix's own x86 packages need no root file
  system, but FEX cannot build them on the phone: `sudo x86-emulator qemu`
  (or quick actions' x86 emulator) switches to QEMU, slower, with which
  Guix builds them (`guix install`, `guix shell`, `guix home` with
  `--system=x86_64-linux`); `sudo x86-emulator fex` switches back to run
  them fast.
- x86 Windows programs through Hangover (experimental): Wine for AArch64
  with FEX or Box64 for the x86 code, `pro1x-hangover-service-type`
  (backend `'fex` or `'box64`).  A 32-bit Direct3D 9 game runs with OpenGL
  on the Adreno (2026-11-29); DXVK does not, turnip offering no Vulkan 1.3
  on the Adreno 610.
- Steam (experimental, no game run yet): `pro1x-steam`, the x86 client
  under FEX; `steam-arm`, Valve's ARM64 client, with the Armv8.1 atomics
  this SoC lacks emulated (LSE-Emu); it reaches its login window.
- The camera app (pro1x-camera-app): photos in 16:9, 4:3 or 1:1, full or
  half size (48 MP, slow), shown as such in the viewfinder;
  tap to focus and expose there, or manual focus with a slider; a long
  press for a metering spot, a circle with a size slider; flash off,
  on, auto or torch; timer; zoom by pinch or 1×/2×/4×; ISO, exposure
  compensation, a night mode and a white balance lock; videos with sound
  on the hardware encoder.  Colours from the phone's stock calibration;
  lens shading and the focus range from the camera module's own
  calibration, in the viewfinder and videos too.
  Being tested: some of this has not run on the phone yet (TODO.org).
- Incoming calls show over the lock screen (not yet tried with a call);
  Calls and the camera open fullscreen in portrait, the previous
  rotation comes back after.
- Chatty and Calls run in the background.
- Volume and brightness keys show a bar for a second (grey when muted).
- Screenshots: Fn+Alt+P (region: with Ctrl); camera button opens
  Snapshot, or takes a picture in it.
- Videos decoded by the phone's hardware (Venus: H.264, HEVC; VP9 fails
  there, so mpv decodes it in software): mpv
  (system settings with `profile=fast`, which leaves the GPU room), and
  Showtime, which hands the decoder's frames straight to the screen (about
  2 % of the CPU for 1080p30).
- Streams and casting (quick actions' Stream): the screen in a browser,
  interactive (touch, keys, sound; for a car or a PC) or read-only, over
  Wi-Fi, the hotspot, USB or Tailscale (Funnel for a public link); Miracast
  and Chromecast mirroring (GNOME Network Displays, on the hardware encoder);
  a video sent to a Chromecast (catt); VLC; Moonlight.  While a browser
  stream shows the panel, the power key dims it rather than blanking it
  and the proximity sensor leaves it on (a blank screen is not captured),
  and a picked-up call pauses the stream.  wl-cast, the browser stream as a project of its
  own, is being tried beside it ([interactive-stream.md](interactive-stream.md)).
- SwayFX 0.6.1: blur behind the 90 % opaque foot (Iosevka); foot server for
  fast menus and terminals.
- The port's Sway, bar and foot settings follow updates; your own files
  add to them ([configure.md](configure.md#files-outside-configscm)).

## Not yet

Mute in calls (not confirmed), headphones (untested), hibernation (the session does not
survive it), an external screen over USB-C (no DisplayPort in the SoC; USB
display adapters are planned).  Suspend works, but froze on wake a few
times since November (UFS not starting again); being investigated.
Details: [README](../README.md#what-works),
[TODO.org](../TODO.org).

## How it is run

The phone's whole system is `~/.config/guix/config.scm`, inheriting the
port's ([configure.md](configure.md)).  The PC builds it and installs it
over USB or Tailscale; each update is a boot-menu entry
([update.md](update.md)).

[install.md](install.md) · [usage.md](usage.md) · [configure.md](configure.md) ·
[update.md](update.md) · [channels.md](channels.md) ·
[troubleshoot.md](troubleshoot.md)
