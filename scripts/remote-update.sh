#!/usr/bin/env bash

# Update the Sonoff NSPanel Pro (Gen 1) over Wi-Fi, with adb as root, without
# opening it. A new super.img first boots once from the stback partition,
# from recovery (boot-v0-stback.img), where a failure returns to Android from
# super; only then is it copied into super. A new boot-v0.img (kernel, device
# tree, command line) first boots once from recovery as well.
#
# Usage: remote-update.sh <step>
#
#   stage    from super: stback <- super.img, recovery <- boot-v0-stback.img
#   trial    from super: reboot once into recovery, Android from stback
#   confirm  from stback: close the watchdog, which otherwise returns the
#            panel to super 15 minutes after the trial's boot
#   promote  from stback: confirm, super <- stback, reboot into super
#   test     from super: recovery <- boot-v0.img, reboot once into it
#   boot     from that test: boot <- boot-v0.img, recovery <- boot-v0-stback.img
#   status   where Android runs from, and which image each partition holds
#
# PANEL is the panel's adb address over the network, such as
# 192.168.1.20:5555. The images are those of aosp/out/SHA256SUMS
# (aosp/repack-boot-v0.sh). Each goes to /data/local/tmp, is checked against
# its sha256 there, written with dd by remote-update-panel.sh (to a partition
# Android does not use), read back from the flash, and removed. A complete
# copy left there by an interrupted step is used again.

set -euo pipefail

STEP=${1:?usage: remote-update.sh stage|trial|confirm|promote|test|boot|status}
PANEL=${PANEL:?set PANEL to the address of the panel, such as 192.168.1.20:5555}
HERE=$(cd "$(dirname "$0")" && pwd)
A=$HERE/../aosp
OUT=$A/out
SUPER=$A/${TREE:-aosptree17}/out/target/product/nspanel/super.img
TMP=/data/local/tmp
HELPER=$TMP/remote-update-panel.sh

adb() { command adb -s "$PANEL" "$@"; }
say() { echo "$(date +%T) $*"; }
die() { echo "error: $*" >&2; exit 1; }

# The image's sha256 in aosp/out/SHA256SUMS, after checking the file against
# it.
sum() {
    local s
    s=$(sed -n "s/^\([0-9a-f]\{64\}\)  $(basename "$1")\$/\1/p" "$OUT/SHA256SUMS")
    [ -n "$s" ] || die "$(basename "$1") is not in $OUT/SHA256SUMS"
    [ "$(sha256sum < "$1" | cut -d' ' -f1)" = "$s" ] || die "$1 does not match SHA256SUMS"
    echo "$s"
}

prop() { adb shell getprop "$1" | tr -d '\r'; }
# Where Android runs from: super or stback.
slot() { local s; s=$(prop ro.boot.super_partition); echo "${s:-super}"; }
need() { [ "$(slot)" = "$1" ] || die "this step needs Android from $1, it runs from $(slot)"; }
panel() { adb shell su 0 sh "$HELPER" "$@"; }

connect() {
    local end=$((SECONDS + 600))
    while [ $SECONDS -lt $end ]; do
        command adb connect "$PANEL" > /dev/null 2>&1 || true
        [ "$(timeout 10 adb -s "$PANEL" shell getprop sys.boot_completed 2>/dev/null |
            tr -d '\r')" = 1 ] && return 0
        sleep 5
    done
    die "no booted Android at $PANEL after 10 minutes"
}

# reboot [reason]: reboot, wait for Android, and say what it runs.
reboot() {
    local i
    say "rebooting${1:+ ($1)}"
    adb reboot ${1:+"$1"} || true
    for i in $(seq 1 60); do
        timeout 5 adb -s "$PANEL" get-state > /dev/null 2>&1 || break
        sleep 1
    done
    connect
    say "Android from $(slot), $(adb shell cat /proc/version | cut -d' ' -f3,13-)"
}

# put <partition> <image>: the image into the partition, read back, unless
# the partition holds it already.
put() {
    local s bytes name
    name=$(basename "$2")
    s=$(sum "$2")
    if holds "$1" "$2"; then
        say "$1 holds $name already"
        return
    fi
    bytes=$(stat -c %s "$2")
    [ "$(head -c 4 "$2" | od -An -tx1 | tr -d ' \n')" != 3aff26ed ] ||
        die "$2 is an Android sparse image"
    # A copy left by an interrupted run is used if it is whole.
    if [ "$(adb shell "sha256sum $TMP/$name 2>/dev/null" | cut -d' ' -f1)" = "$s" ]; then
        say "$name is on the panel already"
    else
        say "sending $name ($bytes bytes)"
        adb push "$2" "$TMP/$name" > /dev/null
    fi
    panel write "$1" "$TMP/$name" "$s" || { adb shell rm -f "$TMP/$name"; exit 1; }
    adb shell rm -f "$TMP/$name"
}

# holds <partition> <image>: whether the partition starts with the image.
holds() {
    [ "$(panel hash "$1" "$(stat -c %s "$2")" | tr -d '\r')" = "$(sum "$2")" ]
}

# The kernel and the boot image's command line of a boot image, as
# /proc/version and /proc/cmdline show them (the v0 header holds the command
# line at byte 64; U-Boot adds the device tree's after it).
# (The kernel also holds the banner without the build number and date.)
kernel() { strings -n 20 "$1" | grep -m1 '^Linux version .* #[0-9]'; }
cmdline() { dd if="$1" bs=1 skip=64 count=512 2>/dev/null | tr -d '\0'; }

connect
adb push "$HERE/remote-update-panel.sh" "$HELPER" > /dev/null
trap 'adb shell rm -f "$HELPER" > /dev/null 2>&1 || true' EXIT
say "Android from $(slot)"

case "$STEP" in
stage)
    need super
    put stback "$SUPER"
    put recovery "$OUT/boot-v0-stback.img"
    say "staged; next: trial"
    ;;
trial)
    need super
    holds stback "$SUPER" || die "stback does not hold super.img; stage first"
    holds recovery "$OUT/boot-v0-stback.img" || die "recovery does not hold boot-v0-stback.img"
    reboot recovery-once
    [ "$(slot)" = stback ] || die "the trial did not boot; Android runs from $(slot) again"
    say "trial running; check it, then confirm or promote within 15 minutes" \
        "of its boot, or it returns to super"
    ;;
confirm)
    need stback
    panel confirm
    ;;
promote)
    need stback
    panel confirm
    panel copy stback super "$(stat -c %s "$SUPER")" "$(sum "$SUPER")"
    reboot
    [ "$(slot)" = super ] || die "Android runs from $(slot) after the promotion"
    say "promoted"
    ;;
test)
    need super
    put recovery "$OUT/boot-v0.img"
    reboot recovery-once
    [ "$(adb shell cat /proc/version | tr -d '\r')" = "$(kernel "$OUT/boot-v0.img")" ] ||
        die "the test did not boot boot-v0.img's kernel"
    say "testing boot-v0.img; next: boot, or a normal reboot to go back"
    ;;
boot)
    need super
    running=$(adb shell cat /proc/cmdline | tr -d '\r')
    [ "$(adb shell cat /proc/version | tr -d '\r')" = "$(kernel "$OUT/boot-v0.img")" ] &&
        [[ "$running" == *"$(cmdline "$OUT/boot-v0.img")"* ]] ||
        die "Android does not run boot-v0.img's kernel and command line; test first"
    put boot "$OUT/boot-v0.img"
    put recovery "$OUT/boot-v0-stback.img"
    say "boot holds boot-v0.img, recovery boot-v0-stback.img"
    ;;
status)
    say "$(adb shell cat /proc/version | cut -d' ' -f3,13- | tr -d '\r')"
    for p in boot recovery; do
        for i in boot-v0.img boot-v0-stback.img; do
            if holds $p "$OUT/$i"; then say "$p: $i"; continue 2; fi
        done
        say "$p: neither boot-v0.img nor boot-v0-stback.img"
    done
    for p in super stback; do
        if holds $p "$SUPER"; then say "$p: super.img"; else say "$p: not super.img"; fi
    done
    ;;
*)
    die "unknown step $STEP"
    ;;
esac
