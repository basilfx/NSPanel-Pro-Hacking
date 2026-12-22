#!/usr/bin/env bash

# Repack AOSP for the vendor U-Boot 2017.09 of the NSPanel Pro 86P, which
# starts boot images v0 only: the kernel (kernel/out/Image), the vendor
# ramdisk of vendor_boot.img followed by the generic ramdisk of init_boot.img
# (as a v4 bootloader would load them), vendor_boot's command line, and a
# resource image with the device tree (kernel/out/rk-kernel-aosp.dtb). Writes
# aosp/out/boot-v0.img, the same with Android from the stback partition as
# aosp/out/boot-v0-stback.img, and SHA256SUMS (with super.img).
#
# Usage: repack-boot-v0.sh [product]
#
# Runs inside the nspanel-ack container (kernel/Dockerfile), from the root of
# the repository, after the builds of the kernel and of Android:
#
#   podman run --rm -v "$PWD":/work -w /work nspanel-ack \
#       aosp/repack-boot-v0.sh
#
# TREE sets another folder than aosp/aosptree17, and SELINUX=permissive
# repacks for permissive mode.

set -euo pipefail

ROOT=/work
TREE=${TREE:-aosptree17}
PRODUCT="$ROOT/aosp/$TREE/out/target/product/${1:-nspanel}"
HOSTBIN="$ROOT/aosp/$TREE/out/host/linux-x86/bin"
KOUT="$ROOT/kernel/out"
OUT="$ROOT/aosp/out"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$OUT"

"$HOSTBIN/unpack_bootimg" --boot_img "$PRODUCT/vendor_boot.img" \
    --out "$TMP/vendor_boot" > /dev/null
"$HOSTBIN/unpack_bootimg" --boot_img "$PRODUCT/init_boot.img" \
    --out "$TMP/init_boot" > /dev/null
cmdline=$("$HOSTBIN/unpack_bootimg" --boot_img "$PRODUCT/vendor_boot.img" \
    --out "$TMP/vendor_boot_args" --format=mkbootimg |
    grep -o -- "--vendor_cmdline '[^']*'" | sed "s/^--vendor_cmdline '//; s/'$//")

# SELinux enforces; SELINUX=permissive repacks for permissive mode.
if [ "${SELINUX:-enforcing}" = permissive ]; then
    cmdline="$cmdline androidboot.selinux=permissive"
fi

if [ -s "$TMP/vendor_boot/bootconfig" ]; then
    echo "error: vendor_boot has a bootconfig, which a v0 image cannot carry" >&2
    exit 1
fi
if [ "$(ls "$TMP/vendor_boot"/vendor_ramdisk* | wc -l)" != 1 ]; then
    echo "error: expected one vendor ramdisk" >&2
    exit 1
fi
cat "$TMP/vendor_boot/vendor_ramdisk00" "$TMP/init_boot/ramdisk" > "$TMP/ramdisk"

cp "$KOUT/rk-kernel-aosp.dtb" "$TMP/rk-kernel.dtb"
(cd "$TMP" && "$KOUT/resource_tool" --pack --image="$TMP/resource.img" \
    rk-kernel.dtb > /dev/null)

# The Android version and security patch level of the build, as a v4
# bootloader would pass them.
prop() { sed -n "s/^$1=//p" "$PRODUCT/system/build.prop"; }
os_version=$(prop ro.build.version.release)
patch_level=$(prop ro.build.version.security_patch | cut -c1-7)

# pack <image> <command line>: a boot image with the header settings of the
# stock boot image. A v0 header has 512 bytes of command line; the device tree
# has the rest.
pack() {
    if [ ${#2} -ge 512 ]; then
        echo "error: command line too long for a v0 header: $2" >&2
        exit 1
    fi
    "$HOSTBIN/mkbootimg" \
        --kernel "$KOUT/Image" \
        --ramdisk "$TMP/ramdisk" \
        --second "$TMP/resource.img" \
        --base 0x10000000 \
        --kernel_offset 0x00008000 \
        --ramdisk_offset 0x01000000 \
        --second_offset 0x00f00000 \
        --tags_offset 0x00000100 \
        --pagesize 2048 \
        --header_version 0 \
        --os_version "$os_version" \
        --os_patch_level "$patch_level" \
        --cmdline "$2" \
        -o "$OUT/$1"
    echo "$1: $(stat -c %s "$OUT/$1") bytes (boot and recovery 64 MiB)," \
        "command line: $2"
}

# boot-v0.img, for boot: Android from super. A fatal error of init reboots into
# recovery once (the device tree's reboot mode recovery-once) instead of into
# Loader mode, which waits for USB: recovery normally holds
# boot-v0-stback.img, so a broken super (a write cut short) falls back to the
# copy in stback.
pack boot-v0.img "$cmdline androidboot.init_fatal_reboot_target=recovery-once"

# boot-v0-stback.img, for recovery: a trial of a new Android from the stback
# partition (remote-update.sh), from which a failure returns to a normal boot
# (Android from super). A fatal error of init reboots normally, a panic
# already does (the device tree), and the hardware watchdog, which the kernel
# feeds, resets the panel 15 minutes after boot unless something opens it by
# then: closing it confirms the trial.
pack boot-v0-stback.img "$cmdline androidboot.super_partition=stback \
androidboot.init_fatal_reboot_target=normal watchdog.open_timeout=900"

(cd "$OUT" && sha256sum boot-v0.img boot-v0-stback.img > SHA256SUMS &&
    (cd "$PRODUCT" && sha256sum super.img) >> SHA256SUMS)
cat "$OUT/SHA256SUMS"
