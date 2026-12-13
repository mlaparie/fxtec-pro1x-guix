# Using the phone

## Sessions

Pick one at tuigreet, the text login (it remembers your last user and
session; F12 for shutdown and reboot):

- **1 Sway**: Super (yellow arrows) is the modifier.  Super+Return
  terminal, Super+q quick actions, Super+m launcher, Super+Tab window
  switcher, Super+i on-screen keyboard, Super+Ctrl+l lock, Super+b bar, Super+y the
  clipboard's URL in mpv (yt-dlp),
  Super+Shift+q close, Super+Ctrl+h all key bindings, Super+Shift+e exit.
- **2 Phosh**: swipe up for the app drawer, down from the top for quick
  settings.
- **3 Sxmo on Sway**: not usable yet (superd missing).

## Keyboard and slider

- Keyboard out: landscape, rotation locked, keyboard light on until 60 s
  without a key.  Keyboard in: auto-rotation (if on in quick actions).
- Fn layer (F(x) key): F1-F12, media, brightness, page keys; layout
  below.

### Keymap

Layout: US international (`us` + `intl`) by default; `xkb-layout` and
`xkb-variant` in config.scm change it (see configure.md), and quick
actions' Keymap view names the one in use.  The figure is drawn for `us`
and `us intl` (layer 4 exists on `us intl` only).  The keys that differ
from a PC keyboard are remapped by keyd (`device/input/keyd.conf`), after the Pro1
keymap from droidian-devices/linux-android-fxtec-pro1 PR #2:

<!-- keymap begin: quick actions show these layers (pro1x-keys); keep their titles and columns -->
```
 Layer 1, base: what each key types (keyd, then us-intl)
 ─────────────────────────────────────────────────────────────────────
  esc  1    2    3    4    5    6    7    8    9    0    -    =    bspc
  tab  q    w    e    r    t    y    u    i    o    p    [    ]    del
    caps a    s    d    f    g    h    j    k    l    ?    '    ret
  sft  `    z    x    c    v    b    n    m    ,    .    /    up   sft
  ctl  sup  fx   alt  \    spc ──────────────  ctl  sup  lft  down rght

 Layer 2: hold Shift (· = as in the base layer)
 ─────────────────────────────────────────────────────────────────────
  ·    !    @    #    $    %    ^    &    *    (    )    _    +    ·
  ·    Q    W    E    R    T    Y    U    I    O    P    {    }    ·
    ·    A    S    D    F    G    H    J    K    L    :    "    ·
  sft  ~    Z    X    C    V    B    N    M    <    >    |    ·    sft
  ·    ·    ·    ·    |    ·   ──────────────  ·    ·    ·    ·    ·

 Layer 3, Fn: hold fx (· = as in the base layer)
 ─────────────────────────────────────────────────────────────────────
  ·    f1   f2   f3   f4   f5   f6   f7   f8   f9   f10  f11  f12  sclk
  ·    ·    wlan ·    ·    ·    ·    ·    ·    ·    \    bri- bri+ ins
    ·    ·    ·    ·    ·    ·    ·    ·    ·    ;    play mute menu
  ·    ·    ·    ·    ·    ·    bt   ·    ·    vol- vol+ |    pgup ·
  ·    ·    fx   ·    agr  kbl ──────────────  ·    ·    home pgdn end

 Layer 4, AltGr: hold fx and Sym, us intl (– = as in the Fn layer)
 ─────────────────────────────────────────────────────────────────────
       –    –    –    –    –    –    –    –    –    –    –    –    –
       ä    –    é    ®    þ    ü    ú    í    ó    ¬    –    –    –
         á    ß    ð    ë              ï    œ    ¶    –    –    –
       `    æ    ·    ©         –    ñ    µ    –    –    ¦    –
            fx        agr  –   ──────────────            –    –    –
```
<!-- keymap end -->

```
  sup   yellow slant arrows: Super, the sway modifier ($mod)
  fx    F(x) key: hold for the Fn layer
  \     key labelled Sym: \ (Shift: |); with fx it is AltGr (agr),
        so fx+Sym+letter types é, ñ etc. on us-intl
  ?     the key right of l types ? (Shift: :)
  /     the key left of up types / (Shift: |)
  ; \ |  on fx+l, fx+p, fx+/ as on the yellow keycaps
  `     sends 102nd, remapped to ` (Shift: ~)
  ` ' ~ ^ "   dead keys on us-intl: ' then e types é, ' then space '
        (' then c types ć, or ç with cedilla? #t in config.scm)
  agr   layer 4: keys the Fn layer takes keep their Fn action there,
        so ç is ' then c (cedilla?) or Compose , c; with Shift too:
        capitals (Ä É Ñ …), ™ § ° ¢ ±; blank: as in the base layer
  wlan, bt   rfkill keys for Wi-Fi and Bluetooth
  fx+alt+p   screenshot (with Ctrl: a region)
  bri-, bri+, vol-, vol+, play, mute   screen brightness, volume, media
  kbl   fx+space: keyboard backlight on / off

 Sway (Super = yellow arrow); all of them: Super+Ctrl+h
 ─────────────────────────────────────────────────────────────────────
  Super+Return, +Shift        terminal (foot server), plain foot
  Super+q, Super+m, Super+Tab quick actions, launcher, window switcher
  Super+BackSpace, +Shift+q   close window
  Super+1…0, Ctrl+Super+1…0   go to / move to workspace; Super+; back
  Alt/Shift+Super+-           scratchpad: put away / bring back
  Alt/Shift+Super+1…0         numbered scratchpad: put away / bring back
  Super+arrows, +Shift        focus, move
  Super+f, Super+space        fullscreen, floating
  Super+h, Super+v            split vertically, horizontally
  Super+e, Super+w, Super+r   split layout, tabs, resize mode
  Super+o, Ctrl+Shift+Super+o window opacity up, down
  Ctrl+Super+o                a new workspace, named in a prompt
  Super+i, Super+b            on-screen keyboard, bar
  Ctrl+Super+l, both volume keys   lock
  Super+Shift+r, +Shift+e     reload sway, exit sway
  Power key, camera button    panel off / on; Snapshot, take a picture
```

`keyd monitor` (as root) shows what each key sends.

The keyboard backlight is on while the keyboard is slid out and the screen
is on (service `pro1x-kbd-backlight`).  Sliding the keyboard out with the
screen off turns the screen on in sway (not yet in Phosh).  Fx+Space switches the
light by hand, as does `brightnessctl -d white:kbd_backlight set 0` (or `1`); it
stays that way until the next slide or screen change.

## Screen

| | |
|---|---|
| power key | screen off / on; held: power menu (Sway) |
| both volume keys together (Sway) | lock, keyboard closed or not |
| double tap, Esc | screen on, while it is off (not in a pocket) |
| idle 150 s | dims to 20% |
| idle 180 s | screen off; locked 2 min later |
| keyboard slid in / out | portrait / landscape |
| rotation (Phosh tile, Sway quick actions) | sensor rotation on or off |
| Sway: edge swipes | top: quick actions, bottom: on-screen keyboard, right: launcher, left: window switcher |

Times and levels are options in `config.scm` ([configure.md](configure.md)).

## Sway's menus

With the keyboard slid in, swipe in from both edges at once for Super:
the next key on the on-screen keyboard acts as Super+key (Esc, the same
swipe, or 5 s cancel).

Quick actions (top swipe, Super+q), the launcher (right swipe, Super+m),
the window switcher (left swipe, Super+Tab) and the power menu (power key
held) are lists: type to filter, arrows to move, Enter to choose, Esc to
close; the same swipe again closes them.  With a menu open, a short press
of the power key is its Enter, a long one closes it.  In quick actions:

- Enter toggles a line (Wi-Fi, Bluetooth, torch…) or opens its choices
  (mobile data, operator, CPU mode, charge limit, keyboard layout…);
- Right and Left step brightness and volume, and turn airplane mode,
  caffeine, torch and the on-screen keyboard on and off; Right opens the
  Wi-Fi and Bluetooth tools; Left on another line closes quick actions;
- Enter or a short power press on Brightness or Volume adjusts it (value
  in yellow between ◂ ▸): the volume keys then step it, held keys repeat;
  Enter, the power key again, Esc, another line or 5 s idle end it;
- the Notifications line opens them, with the text beside (landscape) or
  below (portrait); Del dismisses one;
- the GPU monitor line opens nvtop (GPU load, clock, GPU time per app),
  and CPU mode's choices bpytop, each in its own window;
- Power use shows on its line whether the phone charges, and the draw in
  mA over the last 10 min and since the last charge (from the logger; the
  gauge once when it is off): green under 150 mA, orange over 600 mA,
  faint on USB.  Inside, Left goes back: Logger turns the logger off, on
  until stopped (again after a reboot) or on for 10 min to 24 h, and sets
  its interval (`~/.local/state/pro1x/power.tsv`); Data › Reports picks a
  period (since the last charge, the last hours, a timed run), then Read
  (draw ± deviation, %/h, hours left, the time and draw in each Android
  state, top CPU and battery users, a legend) or Plot (Space picks the
  curves and the screen, suspend and Android strips; any key leaves the
  plot); Data › Live
  redraws the last hour as the log grows; Data › Measure now samples
  10 s to 2 min by process and part.  Unplug first: on USB the current is zero;
- Keymap and keybinds help: Keymap shows the keyboard's base layer, and
  the Shift or Fn layer while that key is held (the figure above); Sway
  keys lists the bindings Super+Ctrl+h shows, filtered as you type;
- NFC: Left turns the radio on or off; Enter or Right opens the wallet,
  which scans a badge, saves it and replays it (experimental);
- Automations lists your own scripts in `~/.config/pro1x/automations`,
  which run in the background while they are on and start at login:
  Enter turns one on or off, C-e edits it with `$EDITOR`, "Add a new
  script" starts from an empty template or an example (a Bluetooth
  device connects: the hotspot and the stream start).  Each logs to
  `~/.local/state/pro1x/automations/`.

Settings changed there last until reboot (operator, CPU mode, charge
limit) unless the line says otherwise; the lasting ones are in
`config.scm`.

## Calls and messages

Calls (GNOME Calls), SMS and MMS (Chatty) work.  In a call, the mute
button is not confirmed to work yet (the other side may still hear you).  On 4G, calls
both ways go through VoLTE (81voltd), which networks without 2G/3G
fallback for calls need.  Without the IMS bearer (81voltd down) a call falls back to 3G and
rings after about 6 s.

MMS need your operator's MMS settings in Chatty (MMSC, MMS APN, proxy with
its port).  Most operators use the data APN for MMS too; check before
entering a separate one.  If yours really has a separate MMS APN, a
reminder notification appears for waiting MMS and the "Fetch MMS" app
downloads them (mobile internet pauses briefly).

## Network

- Wi-Fi and mobile data: Phosh quick settings or GNOME Settings; `nmcli`
  in a terminal; in Sway, quick actions (Right on Wi-Fi: the picker, where
  C-a sets whether a network connects by itself).  Mobile data works on 3G
  and 4G.
  For WPA2 Enterprise (eduroam…): `nm-connection-editor`.
- USB cable to a PC: the phone is `172.16.42.1` (`ssh user@172.16.42.1`).
- Tailscale, if in your configuration: `sudo tailscale up` once.

## Passwords

- Your password (login, lock screen, sudo): `passwd`.  The first boot has
  `123456`; change it then, and again after a reflash (the backup does not
  carry it).
- Another account's, as root: `sudo passwd NAME`.
- The disk passphrase: it is in the LUKS header on
  `/dev/mapper/pro1x-part`, and `sudo guix shell cryptsetup -- cryptsetup
  luksChangeKey /dev/mapper/pro1x-part` changes it (not yet tried on the
  phone; before 2026-11-18 the container was on `/dev/loop0`).  The prompt at boot has the US layout.

## Changing the system: the loop

1. Edit `~/.config/guix/config.scm` (on the phone, or on the PC and copy it
   over).
2. Deploy from the PC: `bash scripts/deploy.sh` ([update.md](update.md)).
3. Log out and in for session changes; reboot for kernel changes.
4. Broken?  `sudo guix system roll-back`, or volume-down at power-on and an
   older entry.

Your Sway and foot files add to the port's, which follow deploys
([configure.md](configure.md#files-outside-configscm)); other home files
can be managed from `config.scm` with Guix Home ([home.md](home.md)).
