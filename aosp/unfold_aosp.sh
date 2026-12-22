#!/usr/bin/env bash

# Fetch AOSP 17 (android-17.0.0_r2) into aosptree17/, with the projects of
# manifests/nspanel.xml as a local manifest, and apply our patches
# (patches-aosp/<project path>/*.patch). Only the newest commit of every
# project (--depth=1). The device tree, device-nspanel/, is copied into the
# tree by build.sh.
#
# Usage: unfold_aosp.sh
#
# Runs inside the nspanel-aosp container (Dockerfile), from the aosp folder:
#
#   podman build -t nspanel-aosp .
#   podman run --rm --userns=keep-id -v "$PWD":/aosp -e HOME=/aosp/.home \
#       -w /aosp nspanel-aosp ./unfold_aosp.sh
#
# TREE sets another folder than aosptree17.

set -ex

LOCAL_PATH=$(pwd)
TREE=${TREE:-aosptree17}

mkdir -p "$TREE"
pushd "$TREE"
repo init -u https://android.googlesource.com/platform/manifest \
    -b refs/tags/android-17.0.0_r2 --depth=1
mkdir -p .repo/local_manifests
cp "$LOCAL_PATH/manifests/nspanel.xml" .repo/local_manifests/nspanel.xml
repo sync -c -j4 --no-tags --no-clone-bundle --retry-fetches=8
popd

for dir in $(cd patches-aosp && find . -name '*.patch' -printf '%h\n' | sort -u); do
    echo "Patching: $dir"
    pushd "$TREE/$dir"
    git am "$LOCAL_PATH/patches-aosp/$dir"/*.patch
    popd
done

echo -e "\n\033[32m   Done   \033[0m"
