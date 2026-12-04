#!/usr/bin/env bash
# .github/guix-failed-logs.sh — after a failed Guix build on CI, print the
# end of each failed builder's log and the state of its outputs in the
# store.  The job log only says "builder for ... failed".
#
# Added for glib's graft, which failed on every run since 2026-11-29 with
# "Permission denied" opening etc/ld.so.cache in its own output, while the
# same graft succeeds as an ordinary user on a PC.
set -uo pipefail

echo "==> daemon: $(ps -o user=,args= -p "$(systemctl show guix-daemon -p MainPID --value)" 2>&1)"
echo "==> umask $(umask); store: $(ls -ld /gnu/store); $(findmnt -no SOURCE,FSTYPE,OPTIONS --target /gnu/store)"
echo "==> /tmp: $(findmnt -no SOURCE,FSTYPE,OPTIONS --target /tmp)"

# Builder logs from this job that end in a failure.
sudo find -L /var/log/guix/drvs -name '*.drv.gz' -mmin -600 2>/dev/null |
while read -r log; do
  sudo zcat "$log" 2>/dev/null | tail -n 30 |
    grep -qE 'ERROR:|Permission denied|error: |failed with exit code' || continue
  rel=${log#/var/log/guix/drvs/}
  drv=/gnu/store/${rel%%/*}${rel#*/}
  drv=${drv%.gz}
  echo
  echo "==> $drv"
  sudo zcat "$log" | tail -n 30
  [ -f "$drv" ] || continue
  { grep -o '("[a-z0-9_-]*","/gnu/store/[^"]*"' "$drv" || true; } |
    sed 's/.*,"//; s/"$//' |
    while read -r out; do
      echo "--- $out"
      sudo ls -la "$out" 2>&1 | head -n 8
      [ -d "$out/etc" ] && sudo ls -la "$out/etc" 2>&1 | head -n 8
      sudo guix gc --list-referrers "$out" >/dev/null 2>&1 &&
        echo "    (valid store item)" || echo "    (not a valid store item)"
    done
done
exit 0
