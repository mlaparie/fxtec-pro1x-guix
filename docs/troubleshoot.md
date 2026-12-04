# Troubleshooting

## The phone does not come back after an update

Hold **volume-down** at power-on, pick an older generation in the U-Boot
menu, then `sudo guix system roll-back` or fix the configuration.  If no
generation boots far enough, pick **Recovery**.

## Recovery

A small system pinned in U-Boot's menu, which deploys and roll-backs do
not replace: the minimal system (`systems/minimal.scm`), with the same
kernel and initrd as the mobile system.  It asks for the passphrase as
usual, then gives:

- a text login on the panel (tty1, keyboard out; tty2-6 with Alt+F2…);
- SSH over USB at 172.16.42.1: root with the deploy key, `user` with its
  password (accounts and passwords are the phone's own);
- Wi-Fi with the networks the phone already knows (`nmcli`, `nmtui`);
- `guix`, `btrfs`, `cryptsetup`, `e2fsck`, `vi` (nvi), `nano`, `emacs`
  (minimal), `rsync`, `scp`/`sftp`, `git`.

The phone's system profile stays the mobile system's, so from the recovery:

```sh
guix system list-generations        # which ones exist
sudo guix system roll-back          # back one generation
sudo guix system switch-generation 355
reboot
```

The U-Boot menu follows within seconds (pro1x-boot-menu runs in the recovery
too).  It does not resume a hibernated session: that image is discarded.

**Install or update it**: each system deploy from the PC
(`scripts/deploy.sh`) builds it too, with the same channels and modules
(it shares the system's kernel and initrd), and when it changed copies it
and links it as `/var/lib/pro1x/recovery.conf` (a GC root; the one before
stays as `recovery-previous.conf`).  `--no-recovery` skips it;
`bash scripts/deploy.sh --recovery [host]` pins it alone.  The menu gets the line
**Recovery, Linux …, pinned DATE**, after the previous generations.  The
line needs a generation that knows it (from 2026-12-04); an older one,
booted, drops it until a newer one runs again.

**Remove it**: `rm /var/lib/pro1x/recovery.conf
/var/guix/gcroots/pro1x-recovery` on the phone, then `herd restart
pro1x-boot-menu`; deploy with `--no-recovery` from then on, or the next
deploy pins it again.

## No SSH over USB

- `ip addr` on the PC: the phone's link should get an address next to
  172.16.42.1.
- Host key changed after a reflash: `ssh-keygen -R 172.16.42.1`.
- Deploy refused as root: the PC's key is not in `/root/.ssh/authorized_keys`
  ([install.md](install.md#5-connect)).

## Logs

| what | where |
|---|---|
| services | `sudo herd status`, `sudo herd status <service>` |
| system and daemons | `/var/log/messages`, `/var/log/*.log` (one per Pro¹x service) |
| sessions | `/tmp/phosh-1000.log`, `/tmp/sway-1000.log`, `/tmp/sxmo-1000.log` |
| kernel | `sudo dmesg` |
| kernel, previous boot (after a freeze or a crash) | `sudo ls /var/log/pstore`: the last kernel messages and crash dumps before a warm reset, gzipped; a long power press or a power cut loses them |
| modem | `mmcli -m 0`, `/var/log/ModemManager.log` |

There is no journalctl: no systemd.

## Known problems

- **No sound, only "Dummy Output":** check `sudo dmesg | grep "fatal
  error"`.  An ADSP crash (sensor core) takes audio with it until reboot.
- **Slower after some hours (Sway):** swaybar leaks memory (about
  0.5 GB an hour with the port's bar; being investigated).  Super+Shift+r
  reloads Sway, which restarts the bar and frees it.
- **LTE:** seen once, not confirmed; 3G works.
- **Settings refuse with "not authorized":** there is no logind; the port
  allows its user through polkit rules for the modem, network and sensors.
  Report other actions.
- **Brightness:** never read `/sys/class/backlight/*/actual_brightness`
  in a script or status bar: it wedges the panel (white screen until
  reboot).
- **Clock at 1970 after boot:** TLS and `guix pull` fail until ntpd sets
  it, once the network is up.

## Never

- Do not erase or restore `persist`, `modemst1/2`, `fsg`, `fsc`
  partitions: they hold the unit's calibration and IMEI.
- Do not stop the modem remoteproc to reset it: reboot.
