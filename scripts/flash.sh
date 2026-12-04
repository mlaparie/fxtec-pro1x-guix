#!/usr/bin/env bash
# scripts/flash.sh — flash U-Boot and an encrypted Guix system onto the F(x)tec Pro¹x
#
# Run with --help for usage.
#
# Writes: dtbo (erase), boot_a, boot_b, vbmeta_a, vbmeta_b, userdata (erase, then
# flash), active slot A.  With --boot-only: boot_a and boot_b alone.  With
# --output: nothing, it stops before.  It never touches persist, modemst1,
# modemst2, fsg or fsc.
#
# The recovery (systems/recovery.scm, see docs/troubleshoot.md) comes with the
# system: a CI rootfs.img has it pinned already (.github/workflows/build.yml);
# for an image built here, the script builds it with the same Guix and adds it
# to the root (scripts/pin-recovery.scm).  Its kernel, initrd and menu line go
# into the plain area, so U-Boot's menu has "Recovery" from the first boot.
# --no-recovery leaves it out; a rootfs.img without it (older CI images, ext4)
# gets it at the first scripts/deploy.sh.
#
# The root is always encrypted (LUKS2): the passphrase is asked here, on the PC,
# and typed at the phone's slide-out keyboard at each boot, in the initrd: plain
# US layout, no keyd: a symbol is where a US keyboard has it (the author's
# passphrase with symbols worked, 2026-11-05).  The unencrypted layout was
# dropped on 2026-12-04 (it could not flash a btrfs root); the systems' initrd
# still boots a phone flashed that way before (services/fde.scm).
#
# State: the encrypted flash runs on the phone since 2026-11-05 (CI rootfs, then
# a btrfs one on 2026-11-08), tested in QEMU (tools/fde-qemu-test.py).  The
# first flash sent an empty userdata (fastboot 7.1.2); now sent as sparse parts
# (mksparse.py).  The script was flash.sh (front end) plus flash-encrypted.sh
# (assembly) until 2026-12-04; merged, the merged script not yet run on a phone.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MANIFEST="$SCRIPT_DIR/../manifest.scm"

ARCH="aarch64-linux"
SYSTEM="systems/mobile.scm"
OPT_UBOOT=""
OPT_DTB=""
OPT_ROOTFS=""
OPT_BOOT_ONLY=false
OPT_OUTPUT=""
OPT_RECOVERY=true
VERBOSE=false

# ── Boot image parameters (Qualcomm SM6115) ──────────────────────────────────
PAGESIZE=4096
BASE=0x00000000
KERNEL_OFFSET=0x00008000
RAMDISK_OFFSET=0x01000000
TAGS_OFFSET=0x00000100

# ── Encrypted layout ─────────────────────────────────────────────────────────
BOOT_MIB=512                    # %pro1x-boot-area-mib in services/fde.scm
LUKS_PAYLOAD_MIB=16
DTB=qcom/sm6115-fxtec-pro1x.dtb
# Fixed, not --pbkdf-force-time: that would be measured on this PC and take far
# longer on the phone, at every boot.
PBKDF_ITERATIONS=4
PBKDF_MEMORY_KIB=262144

die()  { echo "error: $*" >&2; exit 1; }
ask()  { local yn; read -r -p "$1 [Y/n] " yn; [[ "${yn:-Y}" =~ ^[Yy]$ ]]; }
# Run a command, suppressing stderr unless --verbose was passed.
quiet() { if [[ "$VERBOSE" == true ]]; then "$@"; else "$@" 2>/dev/null; fi; }

# Query the guix store DB for when a path was built/substituted.
store_date() {
    python3 - "$1" 2>/dev/null <<'PYEOF'
import sys, sqlite3, datetime
try:
    con = sqlite3.connect('file:/var/guix/db/db.sqlite?mode=ro&immutable=1', uri=True, timeout=2)
    row = con.execute('SELECT registrationTime FROM ValidPaths WHERE path=?',
                      (sys.argv[1],)).fetchone()
    if row:
        print(datetime.datetime.fromtimestamp(row[0]).strftime('%Y-%m-%d %H:%M'))
except Exception:
    pass
PYEOF
}

# Find cached store outputs for CMD ARGS; let user pick one or build new.
# Interactive prompts/listing → stderr. Chosen store path → stdout.
guix_select_or_build() {
    local label="$1"; shift
    local hits=()
    # Phase 1: --dry-run — works for "guix build" (prints output paths when cached).
    local _dry; _dry=$(mktemp)
    { "$@" --dry-run 2>&1 || true; } > "$_dry"
    while IFS= read -r p; do
        [[ -e "$p" ]] && hits+=("$p")
    done < <(grep '^/gnu/store' "$_dry" | grep -v '\.drv$')
    rm -f "$_dry"

    # Phase 2: quick probe — "guix system image --dry-run" silently ignores --dry-run
    # and outputs nothing.  Run without it; if the image is cached the command returns
    # the store path in ~7 s (daemon round-trip).  timeout kills the client if a real
    # build would be needed; daemon state is unaffected by client disconnect.
    if [[ ${#hits[@]} -eq 0 ]]; then
        local _quick
        _quick=$(timeout 15 "$@" 2>/dev/null | grep '^/gnu/store' | grep -v '\.drv$' | tail -1)
        [[ -e "$_quick" ]] && hits+=("$_quick")
    fi

    local choice=""
    if [[ ${#hits[@]} -gt 0 ]]; then
        for i in "${!hits[@]}"; do
            local ts; ts=$(store_date "${hits[$i]}")
            printf "    %d) cached  %s  [%s]\n" "$((i+1))" "${hits[$i]}" "${ts:-unknown}" >&2
        done
        printf "    %d) build new\n" "$((${#hits[@]}+1))" >&2
        local _pick
        read -r -p "    select [1]: " _pick
        _pick="${_pick:-1}"
        if [[ "$_pick" =~ ^[0-9]+$ && "$_pick" -ge 1 && "$_pick" -le "${#hits[@]}" ]]; then
            choice="${hits[$((_pick-1))]}"
        fi
        # selecting "build new" or out-of-range leaves choice empty → falls through to build
    fi

    if [[ -z "$choice" ]]; then
        if [[ ${#hits[@]} -gt 0 ]]; then
            printf "    building %s (guix is deterministic — same image if config unchanged)…\n" \
                "$label" >&2
        else
            ask "    build $label?" || die "Aborted."
        fi
        choice=$(guix_build_path "$@" --fallback)
        [[ -n "$choice" ]] || die "$label build failed"
        local _cached_hit
        for _cached_hit in "${hits[@]}"; do
            if [[ "$choice" == "$_cached_hit" ]]; then
                printf "    (config unchanged — same image as cached)\n" >&2
                break
            fi
        done
    fi
    echo "$choice"
}

# Run CMD, stream output live to stderr, return the last /gnu/store path found.
# Avoids the pipe-buffering that silences guix progress when capturing via $().
# With --verbose, injects --verbosity=3 after 'guix' to stream compile logs.
guix_build_path() {
    local log; log=$(mktemp)
    local cmd=("$@")
    [[ "$VERBOSE" == true ]] && cmd=("${cmd[0]}" "--verbosity=3" "${cmd[@]:1}")
    "${cmd[@]}" 2>&1 | tee /dev/stderr > "$log"
    grep '^/gnu/store' "$log" | grep -v '\.drv' | tail -1
    rm -f "$log"
}

show_help() {
    cat <<EOF
Usage: bash scripts/flash.sh [OPTIONS]

Flash U-Boot and an encrypted Guix system onto the F(x)tec Pro¹x via fastboot.
The root is always encrypted (LUKS2): the script asks for the passphrase, and
the phone asks for it at each boot, typed at the slide-out keyboard (US layout).
The device must be in the stock fastboot mode (hold Vol-Down at power-on).
fastboot commands are run via sudo internally (USB device access).

Options:
  --uboot FILE     Path to u-boot-nodtb.bin
  --dtb FILE       Path to sm6115-fxtec-pro1x.dtb (default: same dir as --uboot)
  --rootfs FILE    Path to rootfs.img (the root alone: btrfs from CI, or ext4)
  --system FILE    Guix system .scm built on (fxtec-pro1x system mobile), whose
                   initrd unlocks the disk  [default: systems/mobile.scm]
  --boot-only      Flash U-Boot alone (boot_a, boot_b): userdata is kept
  --no-recovery    Leave the Recovery entry out (scripts/deploy.sh adds it later)
  --output DIR     Write the images to DIR and stop: nothing is flashed
  -v, --verbose    Show all dd progress and suppress no stderr output
  -h, --help       Show this help

Writes: dtbo (erase), boot_a, boot_b, vbmeta_a, vbmeta_b, userdata (erase,
then flash), active slot A.  --boot-only: boot_a and boot_b only.

Artifact discovery (tried in order for both U-Boot and rootfs):
  1. Explicit flag (--uboot / --rootfs)
  2. Local files, U-Boot only: u-boot-nodtb.bin + sm6115-fxtec-pro1x.dtb
  3. Guix store — checked via "guix build --dry-run"; prints path + date if cached
  4. Guix build — offered interactively if not cached (U-Boot: ~2 h; rootfs: ~30 min)

If guix is in PATH, the script re-execs itself inside "guix shell -m manifest.scm"
for a reproducible tooling environment (fastboot, mkbootimg, util-linux,
e2fsprogs, cryptsetup).  Without guix, those tools must already be installed,
and pro1x-xts-encrypt is still built with guix.

Examples:
  bash scripts/flash.sh
  bash scripts/flash.sh --uboot ~/Downloads/u-boot.bin --rootfs ~/Downloads/rootfs.img
EOF
}

# ── Argument parsing ──────────────────────────────────────────────────────────
# Keep the arguments for the re-exec inside guix shell below: the loop
# consumes them (they were lost, so --uboot and --rootfs were ignored).
ORIG_ARGS=("$@")
while [[ $# -gt 0 ]]; do
    case "$1" in
        --uboot)        OPT_UBOOT="$2";  shift 2 ;;
        --dtb)          OPT_DTB="$2";    shift 2 ;;
        --rootfs)       OPT_ROOTFS="$2"; shift 2 ;;
        --system)       SYSTEM="$2";     shift 2 ;;
        --boot-only)    OPT_BOOT_ONLY=true; shift ;;
        --no-recovery)  OPT_RECOVERY=false; shift ;;
        --encrypt)      shift ;;        # the default now; kept for old commands
        --output)       OPT_OUTPUT="$2"; shift 2 ;;
        -v|--verbose)   VERBOSE=true;    shift ;;
        -h|--help)      show_help; exit 0 ;;
        *.scm)          SYSTEM="$1"; shift ;;
        *) die "Unknown argument: $1  (try --help)" ;;
    esac
done

# ── Tool environment ──────────────────────────────────────────────────────────
# Re-exec inside guix shell for a reproducible tooling environment.
# If guix is not available, fall through and check each tool manually.
if [[ -z "${_IN_GUIX_SHELL:-}" ]] && command -v guix >/dev/null 2>&1; then
    [[ -f "$MANIFEST" ]] || die "manifest.scm not found at $MANIFEST"
    export _IN_GUIX_SHELL=1
    exec guix shell -m "$MANIFEST" -- bash "$0" "${ORIG_ARGS[@]}"
fi
for _t in fastboot mkbootimg partx blkid e2label mke2fs debugfs e2fsck resize2fs cryptsetup python3; do
    command -v "$_t" >/dev/null 2>&1 \
        || die "$_t not found (Guix unavailable; install fastboot mkbootimg util-linux e2fsprogs cryptsetup python3)"
done

# fastboot needs USB device access — wrap with sudo.
# Capture the real path now so sudo gets the store path, not a shell function.
_FASTBOOT_BIN="$(command -v fastboot)"
fastboot() { sudo "$_FASTBOOT_BIN" "$@"; }

TMPDIR=$(mktemp -d)
cleanup() {
    [[ -f "$TMPDIR/volkey.bin" ]] && shred -u "$TMPDIR/volkey.bin"
    [[ -f "$TMPDIR/passphrase.bin" ]] && shred -u "$TMPDIR/passphrase.bin"
    rm -rf "$TMPDIR"
}
trap cleanup EXIT

if [[ "$OPT_BOOT_ONLY" == false && -z "$OPT_ROOTFS" ]]; then
    echo "System: $SYSTEM"
    echo ""
fi

# ── Deploy key ────────────────────────────────────────────────────────────────
# systems/*.scm let root in by SSH with ~/.ssh/pro1x-guix.pub, so that
# scripts/deploy.sh can update the phone, and put that public key in the
# phone user's home (~/.ssh/pro1x-guix.pub) for their own configuration,
# where it is off until they opt in (/etc/guix/config.scm).  Made here once,
# without a passphrase (guix deploy cannot ask for one).  A ready-made rootfs
# (--rootfs, rootfs.img, CI images) carries no key.
DEPLOY_KEY="$HOME/.ssh/pro1x-guix"
if [[ -z "$OPT_ROOTFS" && "$OPT_BOOT_ONLY" == false ]]; then
    if [[ -f "$DEPLOY_KEY.pub" ]]; then
        echo "==> Deploy key: $DEPLOY_KEY.pub"
    else
        echo "==> Making the deploy key $DEPLOY_KEY (keep it: scripts/deploy.sh uses it)"
        mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
        ssh-keygen -q -t ed25519 -N "" -C pro1x-guix -f "$DEPLOY_KEY" \
            || die "ssh-keygen failed"
    fi
    echo ""
fi

# ── Find U-Boot ───────────────────────────────────────────────────────────────
echo "==> U-Boot"
UBOOT_BIN=""
UBOOT_DTB=""

if [[ -n "$OPT_UBOOT" ]]; then
    UBOOT_BIN="$OPT_UBOOT"
    UBOOT_DTB="${OPT_DTB:-$(dirname "$OPT_UBOOT")/sm6115-fxtec-pro1x.dtb}"
elif [[ -f "u-boot-nodtb.bin" && -f "sm6115-fxtec-pro1x.dtb" ]]; then
    UBOOT_BIN="u-boot-nodtb.bin"
    UBOOT_DTB="sm6115-fxtec-pro1x.dtb"
    echo "    local files"
elif command -v guix >/dev/null 2>&1; then
    BUILT=$(guix_select_or_build "u-boot-pro1x" guix build u-boot-pro1x -L modules)
    [[ -d "$BUILT" ]] || die "U-Boot not found: $BUILT"
    UBOOT_BIN="$BUILT/libexec/u-boot-nodtb.bin"
    UBOOT_DTB="$BUILT/libexec/sm6115-fxtec-pro1x.dtb"
else
    die "u-boot-nodtb.bin not found and Guix is not installed — pass --uboot or install Guix"
fi

[[ -f "$UBOOT_BIN" ]] || die "not found: $UBOOT_BIN"
[[ -f "$UBOOT_DTB" ]] || die "not found: $UBOOT_DTB"

# ── Wrap U-Boot as boot.img ───────────────────────────────────────────────────
# U-Boot's ARM64 Image header has text_offset = -0x80000000 (bytes 8-15).
# The Qualcomm ABL rejects that and falls straight back to fastboot.
# Zero the field so ABL sees offset=0 (same as Linux) and accepts the image.
# Gzip-compress and append the DTB so ABL extracts it and passes it in x0.
echo "==> Wrapping U-Boot as boot.img…"
cp "$UBOOT_BIN" "$TMPDIR/u-boot.bin"
chmod +w "$TMPDIR/u-boot.bin"
printf '\x00\x00\x00\x00\x00\x00\x00\x00' \
    | quiet dd of="$TMPDIR/u-boot.bin" bs=1 seek=8 count=8 conv=notrunc
gzip --no-name -9 -c "$TMPDIR/u-boot.bin" > "$TMPDIR/u-boot.bin.gz"
cat "$TMPDIR/u-boot.bin.gz" "$UBOOT_DTB" > "$TMPDIR/u-boot.bin.gz-dtb"
mkbootimg \
    --kernel  "$TMPDIR/u-boot.bin.gz-dtb" \
    --pagesize  $PAGESIZE --base $BASE \
    --kernel_offset  $KERNEL_OFFSET \
    --ramdisk_offset $RAMDISK_OFFSET \
    --tags_offset    $TAGS_OFFSET \
    --output "$TMPDIR/boot.img"
[[ -s "$TMPDIR/boot.img" ]] || die "boot.img is empty"

# U-Boot alone: the menu's environment changes, say.  Userdata is not touched.
if [[ "$OPT_BOOT_ONLY" == true ]]; then
    if [[ -n "$OPT_OUTPUT" ]]; then
        mkdir -p "$OPT_OUTPUT"
        cp "$TMPDIR/boot.img" "$OPT_OUTPUT/"
        echo "==> Wrote $OPT_OUTPUT/boot.img; nothing flashed."
        exit 0
    fi
    echo ""
    echo "==> boot.img ready, device must be in fastboot mode: writes boot_a, boot_b only."
    read -r -p "Flash now? [y/N] " CONFIRM
    CONFIRM="${CONFIRM//$'\r'/}"
    [[ "$CONFIRM" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 0; }
    fastboot flash boot_a "$TMPDIR/boot.img"
    fastboot flash boot_b "$TMPDIR/boot.img"
    fastboot reboot
    exit 0
fi

# ── Find the system image ─────────────────────────────────────────────────────
DISK_IMAGE=""
if [[ -z "$OPT_ROOTFS" ]]; then
    command -v guix >/dev/null 2>&1 \
        || die "Guix is not installed — pass --rootfs (a CI or release rootfs.img)"
    echo "==> System image ($SYSTEM)"
    DISK_IMAGE=$(guix_select_or_build "system image" \
        guix system image --image-type=efi-raw --system="$ARCH" -L modules "$SYSTEM")
    [[ -f "$DISK_IMAGE" ]] || die "System image not found: $DISK_IMAGE"
    # The recovery, with the same Guix and modules: the image's kernel and
    # initrd, so it builds no kernel.
    if [[ "$OPT_RECOVERY" == true ]]; then
        echo "==> Recovery (systems/recovery.scm)"
        RECOVERY_ENTRY=$(guix_build_path guix build --system="$ARCH" -L modules \
                             -f systems/recovery.scm)
        [[ -f "$RECOVERY_ENTRY" ]] || die "recovery build failed"
    fi
fi

# ── Extract root partition ────────────────────────────────────────────────────
# A CI rootfs.img is btrfs (the systems declare a btrfs root, and CI builds
# it so); an image built here, or an older CI one, has an ext4 root, for a
# system that declares ext4.  Either goes into the container as it is.
echo "==> Extracting root partition…"
if [[ -n "$OPT_ROOTFS" ]]; then
    ROOT_FS=$(blkid -o value -s TYPE "$OPT_ROOTFS" 2>/dev/null || true)
    [[ "$ROOT_FS" == btrfs || "$ROOT_FS" == ext4 ]] \
        || die "$OPT_ROOTFS is neither btrfs nor ext4 (${ROOT_FS:-unknown})"
    ROOT="$TMPDIR/root.$ROOT_FS"
    cp --reflink=auto "$OPT_ROOTFS" "$ROOT"
    chmod +w "$ROOT"
else
    ROOT_FS=ext4
    ROOT="$TMPDIR/root.ext4"
    PART_INFO=$(partx -o START,SECTORS -g -n 2 "$DISK_IMAGE")
    PART_START=$(echo "$PART_INFO" | awk '{print $1}')
    PART_SECTORS=$(echo "$PART_INFO" | awk '{print $2}')
    [[ -n "$PART_START" && -n "$PART_SECTORS" ]] || die "Could not read partition table"
    DD_PROGRESS=(); [[ "$VERBOSE" == true ]] && DD_PROGRESS=(status=progress)
    dd if="$DISK_IMAGE" of="$ROOT" \
        bs=512 skip="$PART_START" count="$PART_SECTORS" "${DD_PROGRESS[@]}"
fi
ROOT_MIB=$(( $(wc -c < "$ROOT") / 1048576 ))
[[ "$ROOT_MIB" -gt 0 ]] || die "rootfs is empty"
echo "    root ($ROOT_FS): ${ROOT_MIB} MiB"
if [[ "$ROOT_FS" == ext4 ]]; then
    ACTUAL=$(e2label "$ROOT" 2>/dev/null || true)
    [[ "$ACTUAL" == "guix" ]] || e2label "$ROOT" guix
fi

# ── Recovery, into a root built here ──────────────────────────────────────────
# Guix's image leaves little room: 1 GiB more for what the recovery adds
# (about 220 MB); the phone grows the root to the partition at first boot.
if [[ -n "${RECOVERY_ENTRY:-}" ]]; then
    echo "==> Adding the recovery to the root…"
    truncate -s +1G "$ROOT"
    quiet e2fsck -fy "$ROOT" >/dev/null || true
    resize2fs -f "$ROOT" >/dev/null || die "resize2fs failed"
    MNT="$TMPDIR/root-mnt"
    mkdir -p "$MNT"
    sudo "$(command -v mount)" -o loop "$ROOT" "$MNT"
    sudo "$(command -v guix)" repl -- "$SCRIPT_DIR/pin-recovery.scm" "$MNT" "$RECOVERY_ENTRY" ||
        { sudo "$(command -v umount)" "$MNT"; die "could not add the recovery"; }
    sudo "$(command -v umount)" "$MNT"
    ROOT_MIB=$(( $(wc -c < "$ROOT") / 1048576 ))
fi

# ── Boot files ────────────────────────────────────────────────────────────────
# The plain area as device/boot/pro1x-boot-menu keeps it on the phone: the image's
# own entry, with its store paths under /files, at /boot/extlinux/extlinux.conf,
# where U-Boot reads it.  From the first deploy on, the phone keeps it up to date.
# ext4: read with debugfs; btrfs: mounted read-only (as root: sudo resets PATH,
# the tools by their path).
echo "==> Extracting boot files…"
if [[ "$ROOT_FS" == btrfs ]]; then
    MNT="$TMPDIR/root-mnt"
    mkdir -p "$MNT"
    sudo "$(command -v mount)" -o loop,ro "$ROOT" "$MNT"
    unmount_root() { sudo "$(command -v umount)" "$MNT"; }
    trap 'unmount_root 2>/dev/null; cleanup' EXIT
    read_file() { cat "$MNT$1" 2>/dev/null; }
    extract() {                 # extract IMAGE-PATH TARGET
        mkdir -p "$(dirname "$2")"
        cp "$MNT$1" "$2" 2>/dev/null
        [[ -s "$2" ]] || die "cannot read $1 from the image"
    }
else
    read_file() { debugfs -R "cat $1" "$ROOT" 2>/dev/null; }
    extract() {                 # extract IMAGE-PATH TARGET
        mkdir -p "$(dirname "$2")"
        debugfs -R "dump $1 $2" "$ROOT" 2>/dev/null
        [[ -s "$2" ]] || die "cannot read $1 from the image"
    }
fi
EXTLINUX_CONF=$(read_file /boot/extlinux/extlinux.conf || true)
[[ -n "$EXTLINUX_CONF" ]] || die "no /boot/extlinux/extlinux.conf in the image"

field() { echo "$EXTLINUX_CONF" | awk -v f="$1" '$1 == f { print $2; exit }'; }
KERNEL_PATH=$(field KERNEL)
INITRD_PATH=$(field INITRD)
FDT_DIR=$(field FDTDIR)
[[ -n "$KERNEL_PATH" && -n "$INITRD_PATH" && -n "$FDT_DIR" ]] \
    || die "extlinux.conf lacks KERNEL, INITRD or FDTDIR"

plain_path() { echo "$1" | sed 's|^/gnu/store/|/files/|; s|/lib/dtbs$|/dtbs|'; }
BOOT_DIR="$TMPDIR/boot-area"
extract "$KERNEL_PATH" "$BOOT_DIR$(plain_path "$KERNEL_PATH")"
extract "$INITRD_PATH" "$BOOT_DIR$(plain_path "$INITRD_PATH")"
extract "$FDT_DIR/$DTB" "$BOOT_DIR$(plain_path "$FDT_DIR")/$DTB"

# The recovery pinned in the root, if any: its entry (an extlinux.conf in the
# store), its files.  A CI image links it; one built here, the build above.
RECOVERY_CONF=""
if [[ "$OPT_RECOVERY" == true ]]; then
    if [[ -z "${RECOVERY_ENTRY:-}" && "$ROOT_FS" == btrfs ]]; then
        RECOVERY_ENTRY=$(readlink "$MNT/var/lib/pro1x/recovery.conf" 2>/dev/null || true)
    fi
    if [[ -n "${RECOVERY_ENTRY:-}" ]]; then
        # Its first entry, as device/boot/pro1x-boot-menu reads it.
        RECOVERY_CONF=$(read_file "$RECOVERY_ENTRY" |
            awk '/^[[:space:]]*LABEL[[:space:]]/ { e++ } e == 1' || true)
    fi
    if [[ -n "$RECOVERY_CONF" ]]; then
        rfield() { echo "$RECOVERY_CONF" | awk -v f="$1" '$1 == f { print $2; exit }'; }
        R_KERNEL=$(rfield KERNEL); R_INITRD=$(rfield INITRD); R_FDT=$(rfield FDTDIR)
        [[ -n "$R_KERNEL" && -n "$R_INITRD" && -n "$R_FDT" ]] \
            || die "the recovery's entry lacks KERNEL, INITRD or FDTDIR"
        extract "$R_KERNEL" "$BOOT_DIR$(plain_path "$R_KERNEL")"
        extract "$R_INITRD" "$BOOT_DIR$(plain_path "$R_INITRD")"
        extract "$R_FDT/$DTB" "$BOOT_DIR$(plain_path "$R_FDT")/$DTB"
        echo "    recovery: $RECOVERY_ENTRY"
    else
        echo "    no recovery in this image: the first scripts/deploy.sh pins it"
    fi
fi
if [[ "$ROOT_FS" == btrfs ]]; then
    unmount_root
    trap cleanup EXIT
fi
mkdir -p "$BOOT_DIR/boot/extlinux"
# First entry only: the image has one generation.
echo "$EXTLINUX_CONF" |
    sed 's#\(KERNEL\|INITRD\|FDTDIR\) */gnu/store/#\1 /files/#; s#/lib/dtbs$#/dtbs#' \
    > "$BOOT_DIR/boot/extlinux/extlinux.conf"
if grep -Eq '^ *(KERNEL|INITRD|FDTDIR) +/gnu/store/' "$BOOT_DIR/boot/extlinux/extlinux.conf"; then
    die "extlinux.conf still points into the store, out of U-Boot's reach"
fi
# The Recovery line, as pro1x-boot-menu writes it (slot N+2 = 6 with U-Boot's
# 4 previous generations, the serial gadget moved to N+7): U-Boot reads
# menu.env before its menu.  The phone rewrites both at its first boot.
if [[ -n "$RECOVERY_CONF" ]]; then
    R_LABEL=$(echo "$RECOVERY_CONF" | head -n 1 | sed 's/^[[:space:]]*LABEL[[:space:]]*//')
    {
        echo "TIMEOUT 0"
        echo "PROMPT 0"
        echo "DEFAULT $R_LABEL"
        echo "$RECOVERY_CONF" |
            sed 's#\(KERNEL\|INITRD\|FDTDIR\) */gnu/store/#\1 /files/#; s#/lib/dtbs$#/dtbs#'
    } > "$BOOT_DIR/boot/extlinux/recovery.conf"
    {
        echo "bootmenu_6=$(echo "$R_LABEL, pinned $(date +%F)" | tr -d =)=sysboot scsi 0#userdata any \${scriptaddr} /boot/extlinux/recovery.conf; pause"
        echo "bootmenu_11=Enable serial console gadget=run serial_gadget"
    } > "$BOOT_DIR/boot/extlinux/menu.env"
fi

echo "==> Creating plain boot ext4 (${BOOT_MIB} MiB)…"
mke2fs -q -t ext4 -L guixboot -E lazy_itable_init=0,lazy_journal_init=0 \
    -d "$BOOT_DIR" "$TMPDIR/boot.ext4" "${BOOT_MIB}M"

# ── Passphrase ────────────────────────────────────────────────────────────────
echo ""
echo "Disk encryption passphrase: typed at the phone's keyboard at each boot,"
echo "US layout.  Enter it (will not echo):"
read -rs PASSPHRASE1; echo ""
echo "Confirm passphrase:"
read -rs PASSPHRASE2; echo ""
[[ "$PASSPHRASE1" == "$PASSPHRASE2" ]] || die "passphrases do not match"
[[ -n "$PASSPHRASE1" ]]                || die "passphrase must not be empty"
PASSPHRASE="$PASSPHRASE1"
unset PASSPHRASE1 PASSPHRASE2

# ── pro1x-xts-encrypt ────────────────────────────────────────────────────────
echo "==> pro1x-xts-encrypt"
XTS_PKG=$(guix build pro1x-xts-encrypt -L "$SCRIPT_DIR/../modules" --fallback \
    2>&1 | grep '^/gnu/store' | grep -v '\.drv$' | tail -1)
XTS_ENC="$XTS_PKG/bin/pro1x-xts-encrypt"
[[ -x "$XTS_ENC" ]] || die "pro1x-xts-encrypt not found at $XTS_ENC"

# ── LUKS2 container, in place in userdata.img ─────────────────────────────────
# The header alone goes through a small file; the encrypted root is written straight
# into the image, so the build needs room for the root and the image, not more.
echo "==> Creating LUKS2 header…"
ROOT_SIZE=$(wc -c < "$ROOT")
truncate -s "$(( LUKS_PAYLOAD_MIB + 1 ))M" "$TMPDIR/luks-header.bin"
dd if=/dev/urandom of="$TMPDIR/volkey.bin" bs=64 count=1 2>/dev/null
printf '%s' "$PASSPHRASE" > "$TMPDIR/passphrase.bin"
unset PASSPHRASE
cryptsetup luksFormat \
    --type luks2 --cipher aes-xts-plain64 --key-size 512 \
    --hash sha256 --pbkdf argon2id \
    --pbkdf-memory "$PBKDF_MEMORY_KIB" --pbkdf-parallel 1 \
    --pbkdf-force-iterations "$PBKDF_ITERATIONS" \
    --sector-size 512 --align-payload 32768 \
    --volume-key-file "$TMPDIR/volkey.bin" \
    --key-file        "$TMPDIR/passphrase.bin" \
    --batch-mode "$TMPDIR/luks-header.bin"
shred -u "$TMPDIR/passphrase.bin"

PAYLOAD_BYTES=$(cryptsetup luksDump "$TMPDIR/luks-header.bin" 2>/dev/null | \
    awk '/Data segments:/{f=1} f && /offset:/{gsub(/[^0-9]/,"",$2); print $2; exit}')
[[ -n "$PAYLOAD_BYTES" ]] || die "cannot read the LUKS2 payload offset"
echo "    LUKS2 payload offset: $(( PAYLOAD_BYTES / 1024 / 1024 )) MiB"

echo "==> Assembling userdata image…"
BOOT_BYTES=$(( BOOT_MIB * 1024 * 1024 ))
TOTAL_MIB=$(( BOOT_MIB + PAYLOAD_BYTES / (1024*1024) + (ROOT_SIZE + 1024*1024 - 1) / (1024*1024) ))
truncate -s "${TOTAL_MIB}M" "$TMPDIR/userdata.img"
dd if="$TMPDIR/boot.ext4"       of="$TMPDIR/userdata.img" bs=1M conv=notrunc 2>/dev/null
dd if="$TMPDIR/luks-header.bin" of="$TMPDIR/userdata.img" bs=1M seek="$BOOT_MIB" \
    count="$(( PAYLOAD_BYTES / (1024*1024) ))" conv=notrunc 2>/dev/null

echo "==> Encrypting root partition…"
"$XTS_ENC" "$TMPDIR/volkey.bin" "$TMPDIR/userdata.img" \
    "$(( BOOT_BYTES + PAYLOAD_BYTES ))" < "$ROOT"
shred -u "$TMPDIR/volkey.bin"
rm -f "$ROOT"
echo "    ${TOTAL_MIB} MiB  (${BOOT_MIB} MiB plain boot + $(( TOTAL_MIB - BOOT_MIB )) MiB LUKS)"

# ── vbmeta ────────────────────────────────────────────────────────────────────
# Proper AvbVBMetaImageHeader (256 bytes, big-endian) padded to 4096 bytes.
# flags=2 (VERIFICATION_DISABLED) matches the NixOS port; no keys, algorithm NONE.
python3 -c "
import struct, sys
HEADER = (
    '>4s'   # magic
    'II'    # required libavb version major, minor
    'Q'     # authentication data block size
    'Q'     # auxiliary data block size
    'I'     # algorithm type (0 = NONE)
    'QQ'    # hash offset, size
    'QQ'    # signature offset, size
    'QQ'    # public key offset, size
    'QQ'    # public key metadata offset, size
    'QQ'    # descriptors offset, size
    'Q'     # rollback index
    'I'     # flags
    'I'     # rollback index location
    '48s'   # release string
    '80x'   # reserved
)
hdr = struct.pack(HEADER,
    b'AVB0', 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    2,  # VERIFICATION_DISABLED
    0, b'pro1x-guix'.ljust(48, b'\x00'))
sys.stdout.buffer.write(hdr.ljust(4096, b'\x00'))
" > "$TMPDIR/vbmeta.img"

# ── Confirm & flash ───────────────────────────────────────────────────────────
if [[ -n "$OPT_OUTPUT" ]]; then
    mkdir -p "$OPT_OUTPUT"
    mv "$TMPDIR/boot.img" "$TMPDIR/vbmeta.img" "$TMPDIR/userdata.img" "$OPT_OUTPUT/"
    echo "==> Wrote $OPT_OUTPUT; nothing flashed."
    exit 0
fi

# Fastboot 7.1.2 read this image as empty when it split it itself, and sent
# 0 KB (2026-11-05: the phone then had no /boot/extlinux/extlinux.conf).  So
# the image goes as sparse parts under the download limit, made here.
echo "==> Splitting userdata.img into sparse parts…"
python3 "$SCRIPT_DIR/mksparse.py" --consume "$TMPDIR/userdata.img" "$TMPDIR/userdata" \
    > "$TMPDIR/parts.txt"
rm -f "$TMPDIR/userdata.img"
mapfile -t PARTS < "$TMPDIR/parts.txt"
(( ${#PARTS[@]} > 0 )) || die "no sparse parts written"
echo ""
echo "==> All artifacts ready — device must be in fastboot mode."
echo "    boot.img:     $TMPDIR/boot.img  ($(( $(wc -c < "$TMPDIR/boot.img") / 1024 )) KiB)"
echo "    userdata:     ${#PARTS[@]} sparse parts  (${TOTAL_MIB} MiB)"
echo "    Writes: dtbo (erase), boot_a, boot_b, vbmeta_a, vbmeta_b,"
echo "    userdata (erase, then flash: all data on it is lost), active slot A."
echo ""
read -r -p "Flash now? [y/N] " CONFIRM
CONFIRM="${CONFIRM//$'\r'/}"
[[ "$CONFIRM" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 0; }

echo "==> Erasing dtbo…"
fastboot erase dtbo

echo "==> Flashing U-Boot to both slots (prevents A/B bootloop)…"
fastboot flash boot_a "$TMPDIR/boot.img"
fastboot flash boot_b "$TMPDIR/boot.img"

echo "==> Disabling vbmeta verification on both slots…"
fastboot flash vbmeta_a "$TMPDIR/vbmeta.img"
fastboot flash vbmeta_b "$TMPDIR/vbmeta.img"

# The image ends long before the partition: without this, the old system's
# unencrypted data stays on the flash behind it.
echo "==> Erasing userdata…"
fastboot erase userdata

# -u: fastboot 7.1.2 otherwise erases the whole partition before each part
# (it reports ext4), so only the last part stayed (2026-11-08: U-Boot found
# no /boot/extlinux/extlinux.conf).  It is erased once above.
echo "==> Flashing userdata (${#PARTS[@]} parts)…"
for p in "${PARTS[@]}"; do
    fastboot -u flash userdata "$p" || die "flashing $p failed"
done

echo "==> Setting active slot to A…"
fastboot set_active a

echo "==> Rebooting…"
fastboot reboot

echo ""
echo "Done.  Open the keyboard and type the passphrase when the screen asks."
echo "First boot grows the root to the partition (about 20 s, once)."
echo "SSH (after boot): ssh user@172.16.42.1  (password: 123456 — change it!)"
