#!/usr/bin/env bash

# Build AOSP 17 for the NSPanel Pro 86P (product nspanel): only the images
# of Android itself, as the panel keeps its vendor boot chain. The boot
# images are packed afterwards by repack-boot-v0.sh, with the kernel.
#
# Usage: build.sh [product]
#
# Runs inside the nspanel-aosp container (Dockerfile), from the aosp folder,
# after unfold_aosp.sh:
#
#   podman run --rm --userns=keep-id -v "$PWD":/aosp -e HOME=/aosp/.home \
#       -w /aosp nspanel-aosp ./build.sh
#
# TREE sets another folder than aosptree17, and RELEASE another release
# configuration than cp4a.

# Not -u: the build's envsetup.sh reads unset variables.
set -e

trap 'echo -e "\nbuild.sh interrupted"; exit 1' SIGINT

export TREE=${TREE:-aosptree17}
./build-mesa-host.sh

PRODUCT=${1:-nspanel}

# The device tree lives outside the AOSP checkout (unfold_aosp.sh).
mkdir -p "$TREE/device/sonoff/nspanel"
rsync -a --delete device-nspanel/ "$TREE/device/sonoff/nspanel/"

echo Building the Android
pushd "$TREE"
. build/envsetup.sh
# cp4a: the release configuration (feature flags) of android-17.0.0_r2,
# AOSP's 26Q4 release; trunk_staging would enable flags in development.
lunch "$PRODUCT-${RELEASE:-cp4a}-userdebug"
# No kernel and no verified boot: repack-boot-v0.sh makes the boot image.
make initbootimage vendorbootimage superimage
popd
