#!/usr/bin/env bash

# Build an Android 11 system image for the Sonoff NSPanel Pro (Gen 1).
#
# Usage: build-image.sh <gsi.img> <backup-dir> <out.img>
#
#   gsi.img     phh-treble v313 system-roar-arm64-aonly-vanilla.img,
#               decompressed
#   backup-dir  backup made with backup-panel.sh, from which a few files of
#               the stock firmware are taken (partitions/system.img and
#               partitions/vendor.img)
#   out.img     raw ext4 image, exactly the size of the system partition
#
# Needs e2fsprogs (debugfs, e2fsck, resize2fs) and python3, but no root.

set -euo pipefail

usage="usage: build-image.sh <gsi.img> <backup-dir> <out.img>"
GSI=${1:?$usage}
BACKUP=${2:?$usage}
OUT=${3:?$usage}

HERE=$(cd "$(dirname "$0")" && pwd)
OVERLAY=$HERE/../overlay
STOCK_SYSTEM=$BACKUP/partitions/system.img
STOCK_VENDOR=$BACKUP/partitions/vendor.img
GSI_SHA256=36ab2cb8c89a475b0320ba48013dcd2233730f06ded8c8256532c8c1ceafb32a
PARTITION_BYTES=1610612736  # system partition (mmcblk1p11, 1.5 GiB)
LABEL='u:object_r:system_file:s0'
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

for f in "$GSI" "$STOCK_SYSTEM" "$STOCK_VENDOR"; do
    if [ ! -f "$f" ]; then
        echo "error: $f not found" >&2
        exit 1
    fi
done
if [ "$(sha256sum "$GSI" | cut -d' ' -f1)" != "$GSI_SHA256" ]; then
    echo "error: $GSI is not the decompressed phh-treble v313" \
        "system-roar-arm64-aonly-vanilla.img" >&2
    exit 1
fi

cp --sparse=always "$GSI" "$OUT"

# The panel's vendor declares VNDK 27 (init_27_0 in nonplat_sepolicy.cil), so
# the v26 and v28 VNDK APEXes are dead weight; dropping them makes it fit.
REMOVE=(
    /system_ext/apex/com.android.vndk.v26
    /system_ext/apex/com.android.vndk.v28
)

# Apps a wall panel without a modem, camera, NFC or printer has no use for.
# The telephony framework itself (TeleService, Telecom, TelephonyProvider,
# CarrierConfig) stays: Android 11 assumes it exists, even on Wi-Fi tablets.
REMOVE+=(
    # Telephony and SMS
    /product/priv-app/Dialer /product/app/messaging /product/priv-app/Contacts
    /system_ext/app/WAPPushManager /system_ext/priv-app/EmergencyInfo
    /priv-app/MmsService /priv-app/CellBroadcastLegacyApp /priv-app/CallLogBackup
    /priv-app/ONS /app/CarrierDefaultApp /app/SimAppDialog /app/Stk
    /app/PresencePolling /app/RcsService
    # Camera and media
    /product/app/Camera2 /product/app/Gallery2 /product/app/Music /priv-app/MusicFX
    # NFC
    /app/NfcNci /priv-app/Tag /app/SecureElement
    # Printing
    /app/PrintSpooler /priv-app/BuiltInPrintService /app/PrintRecommendationService
    # Screensavers, wallpapers, demo
    /app/BasicDreams /product/app/PhotoTable /app/LiveWallpapersPicker /app/EasterEgg
    # Other
    /product/app/QuickSearchBox /product/app/Calendar /product/app/DeskClock
    /product/app/Browser2 /app/BookmarkProvider /app/PartnerBookmarksProvider
    /app/SafetyRegulatoryInfo /app/Traceur /priv-app/DynamicSystemInstallationService
)
for d in "${REMOVE[@]}"; do
    if ! debugfs -R "stat $d" "$OUT" 2>/dev/null | grep -q 'Type: directory'; then
        echo "error: $d not found in $GSI" >&2
        exit 1
    fi
done
python3 -I "$HERE/debugfs_rmtree.py" "$OUT" "${REMOVE[@]}" > "$WORK/rm.cmds"
debugfs -w -f "$WORK/rm.cmds" "$OUT" > /dev/null 2>&1
e2fsck -fy "$OUT" > /dev/null || [ $? -le 1 ]
resize2fs -M "$OUT" > /dev/null 2>&1

USED=$(stat -c %s "$OUT")
if [ "$USED" -gt "$PARTITION_BYTES" ]; then
    echo "error: minimised image is $USED bytes, partition is $PARTITION_BYTES" >&2
    exit 1
fi

# Grow the filesystem to fill the partition so there is room to work.
truncate -s "$PARTITION_BYTES" "$OUT"
resize2fs "$OUT" > /dev/null 2>&1

# put <src> <dest> <mode> <gid> [label]: debugfs commands that replace <dest>
# in the image with <src>, owned by root:<gid> and labelled <label>.
put() {
    echo "rm $2"
    echo "write $1 $2"
    echo "set_inode_field $2 mode 0100$3"
    echo "set_inode_field $2 uid 0"
    echo "set_inode_field $2 gid $4"
    echo "ea_set $2 security.selinux ${5:-$LABEL}"
}

# Files of the stock firmware that the image needs. They are taken from the
# panel's own backup instead of being distributed with this repository.
debugfs -R "dump /bin/clean_vendor_storage $WORK/clean_vendor_storage" \
    "$STOCK_SYSTEM" > /dev/null 2>&1
debugfs -R "dump /manifest.xml $WORK/vendor-manifest.xml" \
    "$STOCK_VENDOR" > /dev/null 2>&1
for f in clean_vendor_storage vendor-manifest.xml; do
    if [ ! -s "$WORK/$f" ]; then
        echo "error: $f not found in the stock firmware in $BACKUP" >&2
        exit 1
    fi
done

# The vendor manifest declares a boot control HAL (the panel is A-only) and a
# modem HAL (it has no modem) that never run, so their clients wait for them
# forever. nspanel.rc bind-mounts this copy without them over the original.
python3 -I - "$WORK/vendor-manifest.xml" <<'EOF'
import re
import sys
import xml.etree.ElementTree as ET

path = sys.argv[1]
text = open(path).read()
text = re.sub(
    r'\n[ \t]*<hal format="hidl">\s*'
    r'<name>android\.hardware\.(boot|radio|radio\.deprecated)</name>.*?</hal>',
    "", text, flags=re.S)
header = (
    "<!-- Stock vendor manifest without the boot control and radio HALs,\n"
    "     generated by build-image.sh. Keep the HAL package names out of this\n"
    "     comment: phh-on-boot.sh greps this file for the boot HAL and would\n"
    "     run bootctl again. -->\n")
open(path, "w").write(header + text)
ET.parse(path)
EOF
if grep -qE 'android\.hardware\.(boot|radio)' "$WORK/vendor-manifest.xml"; then
    echo "error: could not strip the vendor manifest" >&2
    exit 1
fi

# Carry over the panel-specific boot script and its helper. The ramdisk's
# init.rk3326.rc starts /system/bin/rootsudaemon.sh as "rootservice" on boot.
# nspanel.rc reports mains power to the battery service (nspanel-battery.sh).
{
    put "$OVERLAY/bin/rootsudaemon.sh" /bin/rootsudaemon.sh 755 2000
    put "$WORK/clean_vendor_storage" /bin/clean_vendor_storage 755 2000
    put "$OVERLAY/bin/nspanel-battery.sh" /bin/nspanel-battery.sh 755 2000
    put "$OVERLAY/etc/init/nspanel.rc" /etc/init/nspanel.rc 644 0
    put "$WORK/vendor-manifest.xml" /etc/nspanel-vendor-manifest.xml 644 0 \
        u:object_r:vendor_configs_file:s0
} > "$WORK/add.cmds"
debugfs -w -f "$WORK/add.cmds" "$OUT" > /dev/null 2>&1

# Fix adbd start order. phh starts adbd_apex at early-fs, but this panel's
# init.rk30board.usb.rc only mounts /dev/usb-ffs/adb at boot, and Android 11's
# adbd only looks for the USB endpoint at startup, so neither USB nor TCP adb
# came up. Instead let the ramdisk's own "adbd" service (started by
# init.usb.configfs.rc once the gadget is ready) run the APEX binary through a
# /system/bin/adbd symlink, and stop phh from starting a second instance.
debugfs -R "dump /etc/init/apex-setup.rc $WORK/apex-setup.rc" "$OUT" > /dev/null 2>&1
sed -i -e 's/^    start adbd_apex$/    # start adbd_apex  (ramdisk adbd service is used instead)/' \
       -e 's/^    restart adbd_apex$/    # restart adbd_apex  (see above)/' "$WORK/apex-setup.rc"
if grep -qE '^\s+(re)?start adbd_apex' "$WORK/apex-setup.rc"; then
    echo "error: could not disable adbd_apex in apex-setup.rc" >&2
    exit 1
fi
{
    put "$WORK/apex-setup.rc" /etc/init/apex-setup.rc 644 0
    echo "symlink /bin/adbd /apex/com.android.adbd/bin/adbd"
    echo "ea_set /bin/adbd security.selinux $LABEL"
} > "$WORK/adbd.cmds"
debugfs -w -f "$WORK/adbd.cmds" "$OUT" > /dev/null 2>&1

# Services the 8.1 init cannot run. Its user table is compiled in and predates
# gpu_service, incidentd and llkd, so init aborts them before exec and they
# crash-loop every few seconds, together with phh's OnePlus alert-slider
# helper (not oneshot, exits at once). Give gpuservice its numeric uid
# (AID_GPU_SERVICE) and drop the others, which a wall panel has no use for.
debugfs -R "dump /etc/init/gpuservice.rc $WORK/gpuservice.rc" "$OUT" > /dev/null 2>&1
sed -i 's/^\([[:space:]]*user\) gpu_service$/\1 1072/' "$WORK/gpuservice.rc"
if ! grep -qE '^[[:space:]]*user 1072$' "$WORK/gpuservice.rc"; then
    echo "error: could not set gpuservice uid" >&2
    exit 1
fi
{
    put "$WORK/gpuservice.rc" /etc/init/gpuservice.rc 644 0
    for rc in incidentd.rc llkd.rc oplus-alert-slider.rc; do
        if ! debugfs -R "stat /etc/init/$rc" "$OUT" 2>/dev/null | grep -q 'Type: regular'; then
            echo "error: /etc/init/$rc not found" >&2
            exit 1
        fi
        echo "rm /etc/init/$rc"
    done
} > "$WORK/services.cmds"
debugfs -w -f "$WORK/services.cmds" "$OUT" > /dev/null 2>&1

# The vendor's 8.1 OMX service (hardware video codecs) loads
# /system/etc/seccomp_policy/mediacodec.policy, but its old minijail cannot
# parse Android 11's @include lines, so it aborts in a loop. It must run: the
# vendor manifest declares IOmx/IOmxStore, so without it every media client
# (including system_server) waits for it forever. Inline the included
# policies, keeping the first rule for each syscall. (nspanel.rc also keeps
# Codec2 off the missing /dev/ion, which is what crashed system_server once
# media worked.)
SECCOMP=/etc/seccomp_policy
for f in mediacodec.policy crash_dump.arm.policy code_coverage.arm.policy; do
    debugfs -R "dump $SECCOMP/$f $WORK/$f" "$OUT" > /dev/null 2>&1
done
awk -F: '/^[[:space:]]*(#|$)/ || /^@include/ { next } !seen[$1]++' \
    "$WORK/mediacodec.policy" "$WORK/crash_dump.arm.policy" \
    "$WORK/code_coverage.arm.policy" > "$WORK/mediacodec.merged"
if grep -q '@include' "$WORK/mediacodec.merged" || [ ! -s "$WORK/mediacodec.merged" ]; then
    echo "error: could not inline mediacodec.policy" >&2
    exit 1
fi
put "$WORK/mediacodec.merged" $SECCOMP/mediacodec.policy 644 0 \
    u:object_r:system_seccomp_policy_file:s0 > "$WORK/seccomp.cmds"
debugfs -w -f "$WORK/seccomp.cmds" "$OUT" > /dev/null 2>&1

# Android 11's framework compatibility matrix for O-MR1 vendors (level 2)
# requires CONFIG_DEVMEM=n, but the panel's Rockchip kernel has it enabled.
# That single mismatch fails the VINTF check, which shows "There's an
# internal problem with your device" on every boot. Drop the requirement.
MATRIX=/etc/vintf/compatibility_matrix.2.xml
debugfs -R "dump $MATRIX $WORK/matrix.xml" "$OUT" > /dev/null 2>&1
python3 -I - "$WORK/matrix.xml" <<'EOF'
import re, sys
text = open(sys.argv[1]).read()
text, n = re.subn(r"\n[ \t]*<config>\s*<key>CONFIG_DEVMEM</key>.*?</config>", "", text, flags=re.S)
if n == 0:
    sys.exit("error: no CONFIG_DEVMEM requirement found in compatibility matrix")
open(sys.argv[1], "w").write(text)
EOF
put "$WORK/matrix.xml" $MATRIX 644 0 > "$WORK/matrix.cmds"
debugfs -w -f "$WORK/matrix.cmds" "$OUT" > /dev/null 2>&1

e2fsck -fn "$OUT"
sha256sum "$OUT"
