#!/bin/sh
# scripts/pro1x-suspend-stress.sh — N suspend/resume cycles with RTC wakes, on
# the Pro¹x as root, logging what the UFS PHY did at every resume.
#
#   scp scripts/pro1x-suspend-stress.sh root@PHONE:/root/
#   ssh root@PHONE 'sh /root/pro1x-suspend-stress.sh -n 20'
#
#   -n CYCLES     how many resumes (default 20)
#   -d "S S ..."  sleep lengths in seconds, used in turn (default
#                 "30 60 30 120 30 300 60 30 600 120": 30 s to 10 min,
#                 about 2.5 min on average, so 20 cycles take ~1 h)
#   -l FILE       log (default /var/log/pro1x-suspend-stress.log, appended)
#   -k            keep going after a UFS error (default: stop at the first)
#   -x            dry run: everything but the suspend (a 2 s sleep instead),
#                 the panel and wakeups untouched; checks the logging
#
# Why: resumes from suspend crashed twice (2026-12-05, 12-07) because the UFS
# PHY never reached PCS ready; about 1 failure in 35 suspends.  The kernel
# since gen 372 waits up to 1 s for PCS ready and logs the PHY state when it
# comes late or never; gen 396+ votes the PHY rails as the stock tree does.
# This script makes many resumes in a short, author-present session.
#
# Each cycle: a marker in the kernel log, a relative RTC alarm, "mem" to
# /sys/power/state, then the kernel lines since the marker about the UFS
# PHY and controller, the wake source, the RPM vmin count (the failure needs
# the SoC power collapse), battery and cable state.  One TSV line per
# cycle, the UFS kernel lines under it, fsynced before the next cycle; a
# "start" line is written and synced before every suspend, so after a crash
# the log's last line names the cycle and its length.  Stops at the first
# UFS error (timed-out, calibrate, Host init, I/O error, hibern8 exit).
#
# Like pro1x-sleep: panel off (OLED), the Bluetooth UART, IPA and gpio-keys
# wakeups off, the accelerometer stream stopped, console level 7 for the
# pstore console; modem wakes (qrtr wake_on_data) off for the run, so only
# the RTC, a key or the power key ends a cycle; all restored at the end.
# The phone's Clocks alarms are not armed meanwhile.
#
# If it crashes (panic=10 reboots into the LUKS prompt): type the
# passphrase, then as root
#   tail -3 /var/log/pro1x-suspend-stress.log       the cycle that died
#   d=/var/log/pstore/$(ls -t /var/log/pstore | head -1)
#   zcat $d/dmesg-ramoops-0.gz | grep -n -e qmp-ufs -e ufshc -e SERDES \
#        -e 'enabled [01]' -e 'clock ' -e gdsc -e 'PM: '
#   zcat $d/console-ramoops-0.gz | tail -80            the console around it
#   ls $d/raw-dmesg-zone-*.gz 2>/dev/null              a dropped record, raw
# "SERDES C_READY 0x.. CMN 0x.. RESET_SM 0x.." with C_READY bit 0 clear means
# the PLL never locked (supply or reference clock); the "enabled" and
# "clock" lines say which rail or clock the kernel believed off.
#
# Confidence: with the old rate p ~ 1/35, n clean cycles leave (1-p)^n of
# the old behaviour: 50 cycles 23 %, 100 cycles 5 %, 150 cycles 1 %.
#
# State: written 2026-12-13, not yet run on the phone (shell-checked).

PATH=/run/current-system/profile/bin:/run/current-system/profile/sbin:$PATH

cycles=20
durations="30 60 30 120 30 300 60 30 600 120"
log=/var/log/pro1x-suspend-stress.log
keep_going= dry=
while getopts "n:d:l:kxh" opt; do
    case "$opt" in
        n) cycles=$OPTARG ;;
        d) durations=$OPTARG ;;
        l) log=$OPTARG ;;
        k) keep_going=1 ;;
        x) dry=1 ;;
        *) sed -n '2,14p' "$0"; exit 1 ;;
    esac
done

[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
[ -w /sys/power/state ] || { echo "no /sys/power/state" >&2; exit 1; }
rtcwake=/sys/class/rtc/rtc0/wakealarm
[ -w "$rtcwake" ] || { echo "no RTC wake alarm" >&2; exit 1; }
[ -d /sys/kernel/debug/qcom_stats ] ||
    mount -t debugfs none /sys/kernel/debug 2>/dev/null
ufshc=$(ls -d /sys/bus/platform/devices/*.ufshc | head -n 1)

ipa=$(ls -d /sys/devices/platform/*/5840000.ipa/power/wakeup 2>/dev/null | head -n 1)
uart=$(ls -d /sys/devices/platform/*/4a8c000.serial/power/wakeup \
             /sys/devices/platform/*/*/4a8c000.serial/power/wakeup \
             2>/dev/null | head -n 1)
gpiokeys=/sys/devices/platform/gpio-keys/power/wakeup
wake_on_data=/sys/module/qrtr/parameters/wake_on_data
led=/sys/class/leds/rgb:status
adsp=
for r in /sys/class/remoteproc/remoteproc*; do
    [ "$(cat "$r/name" 2>/dev/null)" = adsp ] && adsp=$r
done

sway() {                        # swaymsg in every Sway session
    for s in /run/user/*/sway-ipc.*.sock; do
        [ -S "$s" ] || continue
        su -s /bin/sh "$(stat -c %U "$s")" -c "swaymsg -s '$s' '$1'" >/dev/null 2>&1
    done
}
panel() {
    if [ "$1" = on ]; then
        sway 'output * power on'
        sway 'input 1046:9286:Goodix_Capacitive_TouchScreen events enabled'
    else
        sway 'input 1046:9286:Goodix_Capacitive_TouchScreen events disabled'
        sway 'output * power off'
    fi
}
counts() {
    for w in /sys/class/wakeup/wakeup*; do
        echo "$(cat "$w/name") $(cat "$w/event_count")"
    done
}
woke_by() { diff "$1" "$2" | sed -n 's/^> \([^ ]*\) .*/\1/p' | tr '\n' ',' | sed 's/,$//'; }
stat_count() { awk '/^Count:/ { print $2; exit }' "/sys/kernel/debug/qcom_stats/$1" 2>/dev/null || echo -; }
battery() {
    for p in /sys/class/power_supply/*; do
        [ "$(cat "$p/type" 2>/dev/null)" = Battery ] && { cat "$p/capacity"; return; }
    done; echo -
}
usb_online() { cat /sys/class/power_supply/usb/online 2>/dev/null || echo -; }
logline() { printf '%s\n' "$*" >> "$log"; sync -f "$log" 2>/dev/null || sync; }

saved_wake_on_data=$(cat "$wake_on_data" 2>/dev/null)
restore() {
    echo 0 > "$rtcwake" 2>/dev/null
    [ -z "$dry" ] || { rm -f "$before" "$after"; return; }
    [ -n "$uart" ] && echo enabled > "$uart"
    [ -n "$ipa" ] && echo enabled > "$ipa"
    [ -w "$gpiokeys" ] && echo enabled > "$gpiokeys"
    [ -n "$saved_wake_on_data" ] && echo "$saved_wake_on_data" > "$wake_on_data" 2>/dev/null
    [ -w "$led/pattern" ] && echo "0 1000 0 1000" > "$led/pattern"
    dmesg -n 1 2>/dev/null
    herd restart iio-sensor-proxy >/dev/null 2>&1
    herd start pro1x-pocket >/dev/null 2>&1
    herd restart pro1x-shake-torch >/dev/null 2>&1
    panel on
    rm -f "$before" "$after"
}
trap restore EXIT INT TERM

before=$(mktemp) after=$(mktemp)
if [ -z "$dry" ]; then
    herd stop pro1x-shake-torch >/dev/null 2>&1
    [ -n "$uart" ] && echo disabled > "$uart"
    [ -n "$ipa" ] && echo disabled > "$ipa"
    [ -w "$gpiokeys" ] && echo disabled > "$gpiokeys"
    [ -w "$wake_on_data" ] && echo N > "$wake_on_data"
    if [ -w "$led/pattern" ]; then
        echo "0 255 255" > "$led/multi_intensity"; echo "1 1000 1 1000" > "$led/pattern"
    fi
    dmesg -n 7 2>/dev/null
    panel off
fi
suspend() {                     # "mem" to /sys/power/state; dry: a 2 s nap
    if [ -n "$dry" ]; then sleep 2; else echo mem > /sys/power/state 2>/dev/null; fi
}
delta() { case "$1$2" in *-*) echo - ;; *) echo $(($1 - $2)) ;; esac; }

logline "# $(date '+%F %T') pro1x-suspend-stress: $cycles cycles, lengths [$durations]${dry:+ (dry run)}"
logline "# kernel $(uname -r), system $(readlink /run/current-system), spm_lvl $(cat "$ufshc/spm_lvl" 2>/dev/null), battery $(battery) %, usb $(usb_online)"
logline "# date	cycle	planned_s	slept_s	woke_by	vmin+	vlow+	batt%	usb	pcs_us	result"

errors='timed-out|Failed to calibrate|Host init failed|I/O error|hibern8 exit failed|Enabling the controller failed|resume failed|hba vreg|gdsc.*(timeout|stuck)|status stuck'
i=0 n_err=0 n_warn=0 total_slept=0 n_vmin=0
set -- $durations
while [ $i -lt "$cycles" ]; do
    i=$((i + 1))
    dur=$1; shift; set -- "$@" "$dur"       # rotate the list
    mark="pro1x-suspend-stress: cycle $i of $cycles, $dur s"
    logline "$(date '+%F %T')	$i	$dur	start"
    echo "$mark" > /dev/kmsg
    vmin0=$(stat_count vmin) vlow0=$(stat_count vlow)
    fail0=$(cat /sys/power/suspend_stats/fail)
    tries=0 slept=- why=aborted
    while [ $tries -lt 3 ]; do
        tries=$((tries + 1))
        counts > "$before"
        echo 0 > "$rtcwake"; echo "+$dur" > "$rtcwake"
        t0=$(date +%s)
        if suspend; then
            slept=$(( $(date +%s) - t0 ))
            counts > "$after"; why=$(woke_by "$before" "$after"); why=${why:-unknown}
            break
        fi
        counts > "$after"
        logline "$(date '+%F %T')	$i	$dur	-	aborted:$(woke_by "$before" "$after")	-	-	-	-	-	retry"
        sleep 2
    done
    echo 0 > "$rtcwake"
    sleep 1                                  # a crash shows by then
    vmin1=$(stat_count vmin) vlow1=$(stat_count vlow)
    dv=$(delta "$vmin1" "$vmin0") dl=$(delta "$vlow1" "$vlow0")
    lines=$(dmesg | sed -n "/$mark/,\$p" | grep -E -i 'qmp-ufs|ufshc|ufs_device|PCS ready|SERDES|hibern8|I/O error|gdsc|rpm|suspend_stats|Freezing|PM: ' |
            grep -v -e 'PM: suspend entry' -e 'PM: suspend exit' -e 'Freezing' -e 'Restarting' -e 'OOM killer' -e 'resume devices' -e 'suspend devices')
    pcs=$(printf '%s\n' "$lines" | sed -n 's/.*PCS ready after \([0-9]*\) us.*/\1/p' | head -n 1)
    result=ok
    [ -n "$pcs" ] && { result=slow-pcs; n_warn=$((n_warn + 1)); }
    if printf '%s\n' "$lines" | grep -E -q "$errors" ||
       [ "$(cat /sys/power/suspend_stats/fail)" != "$fail0" ]; then
        result=ERROR; n_err=$((n_err + 1))
    fi
    [ "$dv" -gt 0 ] 2>/dev/null && n_vmin=$((n_vmin + 1))
    [ "$slept" != - ] && total_slept=$((total_slept + slept))
    logline "$(date '+%F %T')	$i	$dur	$slept	$why	$dv	$dl	$(battery)	$(usb_online)	${pcs:--}	$result"
    [ -n "$lines" ] && printf '%s\n' "$lines" | sed 's/^/    /' >> "$log" && sync
    if [ -n "$adsp" ] && [ "$(cat "$adsp/state")" = crashed ]; then
        logline "    ADSP crashed on resume, recovering"
        echo recover > "/sys/kernel/debug/remoteproc/${adsp##*/}/recovery" 2>/dev/null
        sleep 5
    fi
    if [ "$result" = ERROR ] && [ -z "$keep_going" ]; then
        logline "# STOP: UFS error at cycle $i (see the kernel lines above, and dmesg)"
        break
    fi
    sleep 5                                  # awake between cycles
done
logline "# $(date '+%F %T') done: $i cycles, $total_slept s asleep, vmin reached in $n_vmin, slow PCS $n_warn, errors $n_err"
tail -n 1 "$log"
[ $n_err -eq 0 ]
