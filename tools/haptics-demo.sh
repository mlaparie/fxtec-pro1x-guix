#!/usr/bin/env bash
# Feel a series of vibration patterns, to pick some for the phone's events.
#   bash tools/haptics-demo.sh              all patterns, numbered, 3 s apart
#   bash tools/haptics-demo.sh 3 10 12      only these
#   bash tools/haptics-demo.sh --dry-run    print them, no vibration
#   bash tools/haptics-demo.sh --list       the list alone
#   bash tools/haptics-demo.sh --gap 5      5 s between patterns
# From the PC, with the output on the PC's terminal:
#   ssh -i ~/.ssh/pro1x-guix root@PHONE bash -s < tools/haptics-demo.sh
#   ssh -i ~/.ssh/pro1x-guix root@PHONE bash -s -- 3 10 < tools/haptics-demo.sh
#
# Plays through pro1x-vibrate (device/input/pro1x-vibrate.c), straight on the
# motor's input device, as root or as a user in the input group; no feedbackd,
# so the profile (silent, quiet, full) does not apply.  Each pattern is
# pro1x-vibrate's arguments: buzz and pause lengths in ms, alternating, a buzz
# with @PCT at that percent of full strength, a pause of 0 joining two buzzes.
# The patterns marked "now:" are those the port plays today (feedbackd's
# theme in services/hardware.scm, the charge-limit service), for comparison.
# The motor's overall strength is config.scm's vibration-level.
#
# State: 2026-12-04, printed with --dry-run only; not yet felt.  The @PCT
# strengths need pro1x-vibrate from that date (a deploy); an older one plays
# them at full strength, and the script says so.

set -u

gap=3
dry=false
list=false
picks=()
while [ $# -gt 0 ]; do
  case "$1" in
  -n | --dry-run) dry=true ;;
  -l | --list) list=true ;;
  -g | --gap)
    gap="$2"
    shift
    ;;
  -h | --help)
    sed -n '2,11p' "$0" 2>/dev/null | sed 's/^# \{0,1\}//'
    exit 0
    ;;
  [0-9]*) picks+=("$1") ;;
  *)
    echo "unknown argument: $1 (try --help)" >&2
    exit 2
    ;;
  esac
  shift
done

# number|name|pattern|now used for
patterns=(
  "1|tick|25|"
  "2|click|35|now: on-screen keys, buttons, menu swipes, power hold, NFC tag seen"
  "3|double tick|35 80 35|"
  "4|triple tick|35 80 35 80 35|"
  "5|short|60|now: fingerprint recognised (lock screen)"
  "6|short double|60 90 60|now: fingerprint not recognised"
  "7|medium|120|now: charger plugged, charging"
  "8|medium double|60 140 60|now: charger plugged, held by the charge limit"
  "9|NFC read|150|now: NFC tag read"
  "10|soft long|400@40|"
  "11|rising|70@25 40 70@50 40 70@75 40 70@100|"
  "12|falling|70@100 40 70@75 40 70@50 40 70@25|"
  "13|swell (joined ramp)|100@20 0 100@40 0 100@60 0 100@80 0 100@100|"
  "14|heartbeat|50 100 90 600 50 100 90|"
  "15|gallop|40 60 40 60 120|"
  "16|soft-strong|150@40 120 150|"
  "17|error buzz-buzz|250 100 250|"
  "18|chat message|300 120 300|now: chat message (message-new-instant)"
  "19|SMS|600 150 600 150 600|now: SMS (message-new-sms)"
  "20|ring (two periods)|1000 500 1000|now: incoming call, repeated while it rings"
)

wanted() { # NUMBER
  [ ${#picks[@]} -eq 0 ] && return 0
  local p
  for p in "${picks[@]}"; do [ "$p" = "$1" ] && return 0; done
  return 1
}

show() { # NUMBER NAME PATTERN NOW
  printf '#%-2s %-20s %-42s %s\n' "$1" "$2" "$3" "$4"
}

if [ "$list" = true ]; then
  for entry in "${patterns[@]}"; do
    IFS='|' read -r num name pattern now <<<"$entry"
    wanted "$num" && show "$num" "$name" "$pattern" "$now"
  done
  exit 0
fi

vibrate=""
if [ "$dry" = false ]; then
  vibrate=$(command -v pro1x-vibrate || true)
  # Not in the profile yet (before the 2026-12-04 deploy): the store copy
  # the charge-limit service uses.
  if [ -z "$vibrate" ]; then
    for v in /gnu/store/*-pro1x-vibrate-*/bin/pro1x-vibrate; do
      [ -x "$v" ] || continue
      vibrate=$v
      "$v" 2>&1 | grep -q '@PCT' && break
    done
  fi
  [ -n "$vibrate" ] || {
    echo "pro1x-vibrate not found; --dry-run prints the patterns" >&2
    exit 1
  }
  "$vibrate" 2>&1 | grep -q '@PCT' ||
    echo "note: this pro1x-vibrate plays every buzz at full strength (@PCT needs a deploy)"
fi

first=true
for entry in "${patterns[@]}"; do
  IFS='|' read -r num name pattern now <<<"$entry"
  wanted "$num" || continue
  [ "$first" = true ] || { [ "$dry" = true ] || sleep "$gap"; }
  first=false
  show "$num" "$name" "$pattern" "$now"
  if [ "$dry" = true ]; then
    echo "    (dry run) pro1x-vibrate $pattern"
  else
    sleep 1 # the number first, then the pattern
    # shellcheck disable=SC2086 # the pattern is a list of arguments
    "$vibrate" $pattern || echo "    pro1x-vibrate failed ($?)"
  fi
done
