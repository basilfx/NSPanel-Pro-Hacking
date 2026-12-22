#!/usr/bin/env bash

# Write the Android 17 port to the Sonoff NSPanel Pro (Gen 1) over USB, in
# the Rockusb (Loader) mode of its bootloader, or put the stock firmware back.
#
# Usage: flash-usb.sh layout
#        flash-usb.sh install
#        flash-usb.sh update
#        flash-usb.sh stock <backup-dir>
#
#   layout   change the partition table from the stock layout to the new one
#            (make-gpt.py), once
#   install  write boot, recovery, super and stback, and wipe metadata and
#            the start of userdata, which Android formats at its first boot
#   update   write boot and super, keeping /data
#   stock    write the stock partition table and partitions back, from the
#            backup made with backup-panel.sh
#
# The images are those of aosp/out/SHA256SUMS (aosp/repack-boot-v0.sh), and
# each is checked against it. Every write is read back. Starts from Loader
# mode, or reboots a running Android into it with adb. Needs rkdeveloptool
# (Pine64's fork, as in Debian and Ubuntu), adb and python3.

set -euo pipefail

usage="usage: flash-usb.sh layout|install|update|stock <backup-dir>"
MODE=${1:?$usage}
HERE=$(cd "$(dirname "$0")" && pwd)
AOSP=$HERE/../aosp
OUT=$AOSP/out
SUPER=$AOSP/${TREE:-aosptree17}/out/target/product/nspanel/super.img
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# Start sectors and sizes in bytes of the partitions that are written.
BOOT=73728
RECOVERY=204800
SUPER_START=1359872
METADATA=4505600
STBACK=5883904
USERDATA=7981056
MIB=$((1 << 20))

fail() {
    echo "error: $*" >&2
    exit 1
}

# checked <image> <max-bytes>: the image is in SHA256SUMS, matches it, is no
# Android sparse image, is whole sectors and fits.
checked() {
    local sum size
    sum=$(sed -n "s/^\([0-9a-f]\{64\}\)  $(basename "$1")\$/\1/p" "$OUT/SHA256SUMS")
    [ -n "$sum" ] || fail "$(basename "$1") is not in $OUT/SHA256SUMS"
    echo "$sum  $1" | sha256sum -c --quiet || fail "$1 does not match SHA256SUMS"
    [ "$(head -c 4 "$1" | od -An -tx1 | tr -d ' \n')" != 3aff26ed ] ||
        fail "$1 is an Android sparse image"
    size=$(stat -c %s "$1")
    [ $((size % 512)) = 0 ] && [ "$size" -le "$2" ] ||
        fail "$1 is $size bytes: not whole sectors, or over $2"
}

loader() {
    rkdeveloptool list 2> /dev/null | grep -q Loader
}

# write <sector> <file> <name>: write the file, and read it back.
write() {
    echo "writing $3 ($(stat -c %s "$2") bytes at sector $1)"
    rkdeveloptool write "$1" "$2"
    rkdeveloptool read "$1" "$(stat -c %s "$2")" "$WORK/readback"
    cmp "$2" "$WORK/readback" || fail "$3 differs after writing"
    rm -f "$WORK/readback"
}

# The layout of the partition table on the panel: stock, aosp or unknown.
panel_layout() {
    rkdeveloptool read 0 $((34 * 512)) "$WORK/gpt.bin" > /dev/null
    python3 "$HERE/make-gpt.py" check "$WORK/gpt.bin"
}

case "$MODE" in
layout|install|update) ;;
stock) BACKUP=${2:?$usage} ;;
*) fail "$usage" ;;
esac

if [ "$MODE" = install ] || [ "$MODE" = update ]; then
    checked "$OUT/boot-v0.img" $((64 * MIB))
    checked "$OUT/boot-v0-stback.img" $((64 * MIB))
    checked "$SUPER" $((1024 * MIB))
fi
if [ "$MODE" = stock ]; then
    (cd "$BACKUP" && sha256sum -c --quiet SHA256SUMS) ||
        fail "$BACKUP does not match its SHA256SUMS"
fi

if ! loader; then
    echo "rebooting the panel into Loader mode"
    adb reboot loader
    for _ in $(seq 1 60); do
        loader && break
        sleep 1
    done
    loader || fail "no device in Loader mode"
fi

layout=$(panel_layout)
echo "partition table: $layout layout"

case "$MODE" in
layout)
    if [ "$layout" = aosp ]; then
        echo "the partition table has the new layout already"
    else
        [ "$layout" = stock ] || fail "not the stock partition table"
        python3 "$HERE/make-gpt.py" convert "$WORK/gpt.bin" "$WORK/gpt-aosp.bin"
        write 0 "$WORK/gpt-aosp.bin" "partition table"
    fi
    ;;
install|update)
    [ "$layout" = aosp ] || fail "change the partition table first (flash-usb.sh layout)"
    write $BOOT "$OUT/boot-v0.img" boot
    write $SUPER_START "$SUPER" super
    if [ "$MODE" = install ]; then
        write $RECOVERY "$OUT/boot-v0-stback.img" recovery
        write $STBACK "$SUPER" stback
        head -c $MIB /dev/zero > "$WORK/zero"
        write $METADATA "$WORK/zero" "metadata (wiped)"
        write $USERDATA "$WORK/zero" "userdata (wiped)"
    fi
    ;;
stock)
    [ "$layout" = aosp ] || [ "$layout" = stock ] || fail "not a known partition table"
    head -c $((34 * 512)) "$BACKUP"/raw/emmc-head-sectors-0-*.bin > "$WORK/gpt-stock.bin"
    [ "$(python3 "$HERE/make-gpt.py" check "$WORK/gpt-stock.bin")" = stock ] ||
        fail "the backup has no stock partition table"
    write 0 "$WORK/gpt-stock.bin" "partition table"
    # The stock partitions that the new layout used, at their stock places.
    while read -r name sector; do
        write "$sector" "$BACKUP/partitions/$name.img" "$name"
    done <<'EOF'
kernel 73728
boot 139264
recovery 204800
system 1359872
metadata 4505600
stback 5883904
userdata 7981056
EOF
    ;;
esac

echo "rebooting the panel"
rkdeveloptool reboot
