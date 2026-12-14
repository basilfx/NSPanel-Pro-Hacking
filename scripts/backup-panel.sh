#!/usr/bin/env bash

# Read-only full backup of the Sonoff NSPanel Pro (Gen 1) eMMC over adb.
#
# Usage: backup-panel.sh <out-dir>
#
# Nothing is written to the panel: every region is streamed with
# `adb exec-out dd` (binary-safe, no PTY) and checked against a SHA-256
# computed on the panel itself. adbd must run as root (`adb root`), which the
# stock firmware allows. Set ANDROID_SERIAL to select the panel if more than
# one device is connected, and ADB to use another adb binary.

set -uo pipefail

OUT=${1:?usage: backup-panel.sh <out-dir>}
ADB=${ADB:-adb}
LIVE=" cache metadata oem userdata "  # mounted read-write; copies are live snapshots

sh_dev() { "$ADB" shell "$1" | tr -d '\r'; }

if [ "$(sh_dev 'id -u')" != 0 ]; then
    echo "error: adbd does not run as root, run 'adb root' first" >&2
    exit 1
fi

mkdir -p "$OUT/partitions" "$OUT/raw" "$OUT/info"
: > "$OUT/device-sha256.txt"
fail=0

# grab <out-file> <dd-args> <label>
grab() {
    local file=$1 ddargs=$2 label=$3 t0 host dev note=""
    t0=$(date +%s)
    "$ADB" exec-out "dd $ddargs 2>/dev/null" > "$OUT/$file"
    host=$(sha256sum "$OUT/$file" | cut -d' ' -f1)
    dev=$(sh_dev "dd $ddargs 2>/dev/null | sha256sum" | cut -d' ' -f1)
    echo "$dev  $file" >> "$OUT/device-sha256.txt"
    if [ "$host" != "$dev" ]; then
        if [[ "$LIVE" == *" $label "* ]]; then
            note=" (live filesystem changed during copy)"
        else
            note=" MISMATCH"
            fail=1
        fi
    fi
    printf '%-28s %12s bytes %4ss%s\n' "$file" "$(stat -c %s "$OUT/$file")" \
        "$(( $(date +%s) - t0 ))" "$note"
}

# The eMMC that holds the partitions, e.g. mmcblk1.
DISK=$(sh_dev 'readlink /dev/block/by-name/system' | sed -E 's|.*/(mmcblk[0-9]+)p[0-9]+$|\1|')
if [ -z "$DISK" ]; then
    echo "error: cannot find the eMMC that holds the system partition" >&2
    exit 1
fi

echo "== info"
sh_dev 'getprop' > "$OUT/info/getprop.txt"
sh_dev 'cat /proc/partitions' > "$OUT/info/proc-partitions.txt"
sh_dev 'ls -l /dev/block/by-name/' > "$OUT/info/by-name.txt"
sh_dev "for p in /sys/block/$DISK/${DISK}p*; do echo \"\$(basename \$p) start=\$(cat \$p/start) size=\$(cat \$p/size) name=\$(grep PARTNAME \$p/uevent | cut -d= -f2)\"; done" \
    > "$OUT/info/partition-sectors.txt"
sh_dev 'cat /proc/cmdline; uname -a; cat /proc/device-tree/model' > "$OUT/info/kernel.txt"
sh_dev 'mount' > "$OUT/info/mounts.txt"

SECTORS=$(sh_dev "cat /sys/block/$DISK/size")
FIRST=$(sh_dev "cat /sys/block/$DISK/${DISK}p1/start")

# The area before the first partition holds the partition table, the
# bootloader and Rockchip's vendor storage (MAC addresses, licence).
echo "== raw"
grab "raw/emmc-head-sectors-0-$((FIRST - 1)).bin" \
    "if=/dev/block/$DISK bs=512 count=$FIRST" head
grab raw/emmc-tail-last-2048-sectors.bin \
    "if=/dev/block/$DISK bs=512 skip=$((SECTORS - 2048)) count=2048" tail
for boot in boot0 boot1; do
    grab "raw/${DISK}${boot}.bin" "if=/dev/block/${DISK}${boot} bs=1048576" "$boot"
done

echo "== partitions"
for p in $(sh_dev 'ls /dev/block/by-name/'); do
    grab "partitions/$p.img" "if=/dev/block/by-name/$p bs=1048576" "$p"
done

(cd "$OUT" && find raw partitions -type f | sort | xargs sha256sum > SHA256SUMS)
echo "== done (fail=$fail)"
exit $fail
