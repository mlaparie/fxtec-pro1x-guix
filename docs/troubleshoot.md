# Troubleshooting

## The phone does not come back after an update

Hold **volume-down** at power-on, pick an older generation in the U-Boot
menu, then `sudo guix system roll-back` or fix the configuration.  If no
generation boots far enough, pick **Recovery**.  If even that fails, see
[Truly broken phone](#truly-broken-phone).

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
State: pinned on the phone since 2026-12-04, not yet booted there.

**Install or update it**: a phone flashed with `scripts/flash.sh` has it
from the first boot (CI's rootfs.img from 2026-12-04 on, or an image the
script builds).  Each system deploy from the PC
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

## Truly broken phone

Use the first that works:

1. **An older generation** in U-Boot's menu (it opens at every boot and
   counts down; volume keys move, power picks), then `sudo guix system
   roll-back`.
2. **Recovery**, in the same menu, below the generations (see above).
3. **The RAM rescue**, when the menu does not show, no entry reaches the
   passphrase prompt, or the disk must be repaired from outside the
   systems.  It is a boot image that the stock bootloader loads into RAM
   with `fastboot boot`: it writes nothing to the phone, and the next
   power-on boots as before.

### The RAM rescue

Get `pro1x-rescue.img`: a release's file, or the `rescue-pro1x` artifact
of a CI run (Actions, "Build Pro1X images").  Its root password is
`123456`.  Built on your PC, it takes your deploy key instead (no
password); the kernel must already be in the PC's store (from CI, the
`kernel-pro1x` artifact imported with `guix archive --import`), never
built there:

```sh
guix time-machine -C channels-ci.scm -- \
    build --system=aarch64-linux -L modules -f systems/rescue.scm
```

Start it, phone on USB:

1. Power off.  Hold **volume-down** and press **power**, keeping
   volume-down held until the stock fastboot screen
   ([install.md](install.md#3-flash-in-fastboot-mode)).
2. On the PC: `fastboot boot pro1x-rescue.img` (`sudo` if fastboot cannot
   open the device).  Not `fastboot flash`: flashed, it would replace
   U-Boot.
3. A root shell opens on the panel, keyboard out (plain US layout, no Fn
   layer; Alt+F2 for a second one).  Over USB, from the PC (a new host key
   at each boot):

   ```sh
   ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
       [-i ~/.ssh/pro1x-guix] root@172.16.42.1
   ```

In the rescue:

```sh
pro1x-unlock          # passphrase; root at /mnt, plain boot area at /boot
ls /mnt/var/guix/profiles/          # system-N-link: the generations
ls /boot/boot/extlinux/             # U-Boot's files: extlinux.conf (current),
                                    # prev1.conf … prev4.conf, recovery.conf
```

- **Boot an older generation by default**, when the menu cannot be used:
  `cp /boot/boot/extlinux/extlinux.conf /boot/boot/extlinux/extlinux.conf.broken`,
  then `cp /boot/boot/extlinux/prev1.conf /boot/boot/extlinux/extlinux.conf`
  (`recovery.conf` for the Recovery).  Reboot; once it is up, `sudo guix
  system roll-back` (or `switch-generation N`) before any other reboot:
  the phone rewrites `extlinux.conf` at each boot from the current
  generation.
- **Check the file systems**, unmounted: `umount /mnt`, then `btrfs check
  --readonly /dev/mapper/pro1x-crypt`; the plain area: `umount /boot`,
  `e2fsck -f` on its loop device (`losetup -a`).  Repairs (`btrfs check
  --repair`) only with a copy of the data.
- **Copy data off**, from the PC (the rescue has no scp or sftp server):

  ```sh
  rsync -a -e 'ssh -i ~/.ssh/pro1x-guix' root@172.16.42.1:/mnt/home/user/ pro1x-home/
  ssh root@172.16.42.1 tar -C /mnt/home -cf - user | tar -xf -
  ```

- **Leave**: `sync; umount /boot /mnt; cryptsetup close pro1x-crypt; reboot -f`.

If U-Boot itself is broken (no menu at all), copy the data off first, then
reflash U-Boot alone: `bash scripts/flash.sh --boot-only` writes `boot_a`
and `boot_b` and keeps userdata.

**Never**, from the rescue or anywhere: write, erase or "restore" the
`persist`, `modemst1`, `modemst2`, `fsg` or `fsc` partitions.  They hold
this phone's own calibration, IMEI and modem data; there is no other copy,
and losing them is permanent.  Do not delete generations (`guix system
delete-generations`, or `guix gc` after it): they are the way back.  The
rescue writes only what you type.

State: the rescue was booted in QEMU (shell, SSH, unlock and mounts), not
yet on the phone.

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
- **Frozen on wake from suspend:** rare (UFS does not start again; being
  investigated).  Wait 30 s before a long press: a kernel panic reboots
  by itself after 10 s and keeps its log in `/var/log/pstore`.
- **Slower after some hours (Sway):** swaybar's leak was fixed in json-c
  (2026-10-31); if the bar grows again, Super+Shift+r reloads Sway, which
  restarts it.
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
