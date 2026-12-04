#!/usr/bin/env bash
# scripts/install-recovery.sh — pin the recovery system in the phone's boot menu
#
# Usage: bash scripts/install-recovery.sh [host]      (default 172.16.42.1)
#
# Builds systems/recovery.scm (the Recovery entry of systems/minimal.scm,
# an extlinux.conf whose closure is the whole minimal system) for aarch64
# on this host, with channels-lock.scm and this tree's modules, copies what
# the phone lacks as root over SSH, and links it as
# /var/lib/pro1x/recovery.conf, a GC root (/var/guix/gcroots/pro1x-recovery).
# The one it replaces stays as recovery-previous.conf, also a GC root.
# Then the phone's pro1x-boot-menu copies its kernel and initrd to the plain
# area and adds the "Recovery" line to U-Boot's menu (device/boot/pro1x-boot-menu).
# Deploys and roll-backs do not change the pin: only this script does.
#
# The phone's running generation must have this tree's pro1x-boot-menu, or
# the line does not appear (the script says so).  The kernel must already
# be in this host's store (the same derivation as the mobile system's, from
# CI: scripts/deploy.sh --from-ci): the script stops rather than build it
# under QEMU.
#
# Environment: PRO1X_GUIX_FLAGS, extra options for guix build.
#
# State: written 2026-12-04; build-tested, not yet run against the phone.

set -euo pipefail

cd "$(dirname "$0")/.."

host="${1:-172.16.42.1}"
ssh_root=(ssh -i "$HOME/.ssh/pro1x-guix" -o IdentitiesOnly=yes -o BatchMode=yes "root@$host")
guix_tm=(guix time-machine -C channels-lock.scm --)
build=(build ${PRO1X_GUIX_FLAGS:-} --system=aarch64-linux -L "$PWD/modules")

df -h /gnu/store | tail -1

# The kernel, never built here.
kdrv=$("${guix_tm[@]}" "${build[@]}" -d \
           -e '(@ (fxtec-pro1x packages kernel) linux-pro1x)')
kernel=$(sed -n 's/^Derive(\[("out","\([^"]*\)".*/\1/p' "$kdrv")
if [[ -z "$kernel" || ! -e "$kernel" ]]; then
    echo "error: kernel ${kernel:-of $kdrv} is not in this store; import CI's" >&2
    echo "       (scripts/deploy.sh --from-ci) rather than build it here." >&2
    exit 1
fi

entry=$("${guix_tm[@]}" "${build[@]}" -f systems/recovery.scm | tail -1)
echo "Recovery entry: $entry"
sed -n 's/^  APPEND //p' "$entry" | tr ' ' '\n' | grep '^gnu.system='

"${ssh_root[@]}" df -h / | tail -1
# A phone's own reconfigure rewrites its ACL without this host's key.
"${ssh_root[@]}" guix archive --authorize < /etc/guix/signing-key.pub
missing=$(guix gc -R "$entry" | "${ssh_root[@]}" \
    'while read -r p; do test -e "$p" || echo "$p"; done')
if [[ -n "$missing" ]]; then
    echo "Copying $(wc -l <<< "$missing") store items to the phone."
    guix archive --export $missing |
        "${ssh_root[0]}" -C "${ssh_root[@]:1}" guix archive --import
fi

"${ssh_root[@]}" "set -e
    cd /var/lib/pro1x
    if [ \"\$(readlink recovery.conf 2>/dev/null)\" != '$entry' ]; then
        if [ -L recovery.conf ]; then
            ln -sfn \"\$(readlink recovery.conf)\" recovery-previous.conf
            ln -sfn /var/lib/pro1x/recovery-previous.conf \
                /var/guix/gcroots/pro1x-recovery-previous
        fi
        ln -sfn '$entry' recovery.conf.new
        mv -T recovery.conf.new recovery.conf
    fi
    ln -sfn /var/lib/pro1x/recovery.conf /var/guix/gcroots/pro1x-recovery
    herd restart pro1x-boot-menu >/dev/null
    sleep 5
    if grep -q '/boot/extlinux/recovery.conf' /boot/boot/extlinux/menu.env \
            /boot/extlinux/menu.env 2>/dev/null; then
        echo 'Pinned: U-Boot menu has the Recovery line.'
    else
        echo 'Pinned, but the running generation does not write the Recovery'
        echo 'line yet: deploy one with this tree first.'
    fi"
