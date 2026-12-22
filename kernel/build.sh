#!/usr/bin/env bash

# Build the Android common kernel android17-6.18 for the Sonoff NSPanel Pro
# (Gen 1): out/Image, its device tree out/rk-kernel-aosp.dtb, and
# out/resource_tool, which aosp/repack-boot-v0.sh packs them with.
#
# Usage: build.sh
#
# Runs inside the nspanel-ack container (Dockerfile), with the repository
# mounted on /work:
#
#   podman build -t nspanel-ack kernel
#   podman run --rm -v "$PWD":/work -w /work/kernel nspanel-ack ./build.sh
#
# Fetches what it needs into src/, at pinned revisions: the kernel,
# WallView's board support (patches and device tree), the Wi-Fi firmware from
# linux-firmware, and resource_tool from Rockchip's kernel. The Bluetooth
# firmware is taken from the backup of the panel ($BACKUP, by default
# backup/ in the repository). JOBS sets the number of parallel jobs.

set -euo pipefail

WORK=$(cd "$(dirname "$0")" && pwd)
SRC=$WORK/src
OUT=$WORK/out
KBUILD=$OUT/kbuild
KSRC=$SRC/common
BACKUP=${BACKUP:-$WORK/../backup}
JOBS=${JOBS:-$(nproc)}
DTS=px30-nspanel-pro-86p-aosp
MAKE=(make -C "$KSRC" O="$KBUILD" ARCH=arm64 LLVM=1 -j"$JOBS")

KERNEL_URL=https://android.googlesource.com/kernel/common
KERNEL_REV=c63a12fac62dcb5fcc040d543e5afae8104dbd4f
WALLVIEW_URL=https://raw.githubusercontent.com/bzumik1/wallview/45099d5327b4b61c5906264af654db792fb41509/kernel
FIRMWARE_URL=https://git.kernel.org/pub/scm/linux/kernel/git/firmware/linux-firmware.git/plain
ROCKCHIP_URL=https://raw.githubusercontent.com/rockchip-linux/kernel/95a3ad83f7f90e0e672b9c99b0858b4964318667

# fetch <url> <file> <sha256>: download the file, unless it is there, and
# check it.
fetch() {
    if [ ! -f "$2" ]; then
        mkdir -p "$(dirname "$2")"
        curl -fsSL -o "$2.tmp" "$1"
        mv "$2.tmp" "$2"
    fi
    if ! echo "$3  $2" | sha256sum -c --quiet; then
        echo "error: $2 is not the expected file" >&2
        exit 1
    fi
}

# The kernel, at the revision the patches are made for.
if [ ! -d "$KSRC/.git" ]; then
    echo "[kernel] fetching the Android common kernel"
    git init -q "$KSRC"
    git -C "$KSRC" fetch -q --depth 1 "$KERNEL_URL" "$KERNEL_REV"
    git -C "$KSRC" checkout -q FETCH_HEAD
fi
if [ "$(git -C "$KSRC" rev-parse HEAD)" != "$KERNEL_REV" ]; then
    echo "error: $KSRC is not at $KERNEL_REV" >&2
    exit 1
fi

# WallView's board support for the mainline kernel, which applies to the
# Android common kernel as well.
while read -r sum file; do
    fetch "$WALLVIEW_URL/$file" "$SRC/wallview/$file" "$sum"
done <<'EOF'
35624f4b14ee9a2298776a544a7d00b211ad0f26d4360fb1a2cf1a33750d130c dts/px30-itead-nspanel-pro.dts
c65785ca4687b29030791d8eb9c759b05f754d27c9e4fe319dd21272604f81f9 patches/0001-drm-panel-add-itead-nspanel-pro.patch
582aad95841a4fd64e427c06b429d8f4f524076c0a9afbea89ef319ac5ffdafb patches/0002-input-hynitron-cstxxx-add-cst226se.patch
ba1aeee81b2c848412418b96f7f4c0c209f35876820e54fd962250b766fc01d4 patches/0003-bluetooth-btrtl-rtl8723ds-broken-ext-features-page-2.patch
111a33c9036eaa7b718b463f999224ff1737038df41e6a681a25c5a04a2444b2 patches/0004-input-hynitron-cstxxx-ack-failed-reads.patch
562fb85e8c829b7a64b1a4ccb54fa91e40ccd67b699cc924d419b1c0ae4e5a3d patches/0005-soc-rockchip-px30-dram-rate.patch
c9cc114161cf8585af7e700309584832a2470193611afc1bd3452864cbf89f9b patches/0006-thermal-rockchip-stop-auto-mode-before-reset.patch
48c4d915cabc86edf953811a3e2182248cfbdbee3b37f6c027b3ec876a26ead4 patches/0007-thermal-rockchip-detect-and-restart-stuck-adc.patch
2ce7da8447dc2f88669bc80dbe1d69082f9232381375c899e5426bd700c30238 patches/0008-drm-panel-itead-nspanel-pro-add-90-hz-mode.patch
fbe7da5189dffcc2e9cc1fe254da716f0c8a421d6f03ae0440c38e1b5ae79bad patches/0009-watchdog-dw-wdt-start-at-boot.patch
f3df624a7a8a1df1e529a88cd3ede3a2f0afa875d41116ad971ea4f32410ee00 patches/0010-asoc-rk817-mic-boost-control.patch
e9c105c39f408848e2558f47fb5f962fd98394a5d3ee638a53fdac5aee7bc44c patches/0011-mfd-rk8xx-no-pmic-restart-for-a-warm-reboot.patch
EOF

# Built into the kernel (CONFIG_EXTRA_FIRMWARE): the Wi-Fi firmware from
# linux-firmware 20251111, and the Bluetooth firmware of the RTL8723DS, which
# is not in linux-firmware, from the stock vendor partition of the backup.
fetch "$FIRMWARE_URL/rtw88/rtw8723d_fw.bin?h=20251111" \
    "$SRC/firmware/rtw88/rtw8723d_fw.bin" \
    9c64e079815a333a3f7b731be7cc0be65206ebc883891659dc8ff5ed36a5e2f5
mkdir -p "$SRC/firmware/rtl_bt"
for name in fw config; do
    file=$SRC/firmware/rtl_bt/rtl8723ds_$name.bin
    if [ ! -f "$file" ]; then
        if [ ! -f "$BACKUP/partitions/vendor.img" ]; then
            echo "error: no $BACKUP/partitions/vendor.img for the Bluetooth firmware" >&2
            exit 1
        fi
        debugfs -R "dump /etc/firmware/rtl8723ds_$name $file" \
            "$BACKUP/partitions/vendor.img" 2> /dev/null
    fi
done
if ! printf '%s\n' \
        "e4d891489337086e61a6be5d4544b918fabf199e2261550c208d5a2a2d2cdcd0  $SRC/firmware/rtl_bt/rtl8723ds_fw.bin" \
        "6ddeb15f23588053e00cb08d25588bd7cf98d60fa93d9478efcef4ae8064a7ac  $SRC/firmware/rtl_bt/rtl8723ds_config.bin" |
        sha256sum -c --quiet; then
    echo "error: the Bluetooth firmware is not the expected one" >&2
    exit 1
fi

# The tool that packs the device tree into the resource image, which the
# stock U-Boot reads it from.
fetch "$ROCKCHIP_URL/scripts/resource_tool.c" "$SRC/resource_tool.c" \
    d565a15c6c95871b762fc3599ef37bdbc4de63f6190f4f889b25ac335266b9e4

# Apply each patch once: WallView's, then ours. Later patches change files
# of earlier ones, so a reverse check cannot tell what is in; the applied
# ones are listed in the tree instead.
APPLIED=$KSRC/.nspanel-patches
touch "$APPLIED"
for p in "$SRC"/wallview/patches/*.patch "$WORK"/patches/*.patch; do
    name=${p#"$SRC"/}
    name=${name#"$WORK"/}
    id="$name $(sha256sum < "$p" | cut -c1-16)"
    if grep -qxF "$id" "$APPLIED"; then
        echo "[kernel] already applied $name"
    elif git -C "$KSRC" apply "$p"; then
        echo "$id" >> "$APPLIED"
        echo "[kernel] applied $name"
    else
        echo "error: $name does not apply" >&2
        exit 1
    fi
done

DTSDIR=$KSRC/arch/arm64/boot/dts/rockchip
cp "$SRC/wallview/dts/px30-itead-nspanel-pro.dts" "$WORK/$DTS.dts" "$DTSDIR/"
grep -q "$DTS.dtb" "$DTSDIR/Makefile" ||
    echo "dtb-\$(CONFIG_ARCH_ROCKCHIP) += $DTS.dtb" >> "$DTSDIR/Makefile"

mkdir -p "$KBUILD"
"${MAKE[@]}" gki_defconfig
(
    cd "$KSRC"
    KCONFIG_CONFIG="$KBUILD/.config" scripts/kconfig/merge_config.sh -m \
        -O "$KBUILD" "$KBUILD/.config" "$WORK/nspanel-pro-86p.config" > /dev/null
)
"${MAKE[@]}" olddefconfig

# Every symbol of the fragment must have stuck, also the ones it turns off.
bad=0
while IFS= read -r line; do
    case "$line" in
    CONFIG_*=*)
        if ! grep -qxF "$line" "$KBUILD/.config"; then
            echo "error: $line did not stick" >&2
            bad=1
        fi
        ;;
    "# CONFIG_"*" is not set")
        sym=${line#"# "}
        sym=${sym%" is not set"}
        if grep -q "^$sym=" "$KBUILD/.config"; then
            echo "error: $line did not stick" >&2
            bad=1
        fi
        ;;
    esac
done < "$WORK/nspanel-pro-86p.config"
[ $bad = 0 ] || exit 1

"${MAKE[@]}" Image "rockchip/$DTS.dtb"
cp "$KBUILD/arch/arm64/boot/Image" "$OUT/Image"
cp "$KBUILD/arch/arm64/boot/dts/rockchip/$DTS.dtb" "$OUT/rk-kernel-aosp.dtb"
cp "$KBUILD/.config" "$OUT/config"
clang -O2 -o "$OUT/resource_tool" "$SRC/resource_tool.c"

(cd "$OUT" && sha256sum Image rk-kernel-aosp.dtb > SHA256SUMS)
echo "[kernel] done"
