#!/usr/bin/env bash

# Configures FFmpeg (vendor/ffmpeg, with the V4L2 Request API) for the
# panel's Codec2 service and builds it once with the tree's clang, for
# gen-android-bp.py, which turns the result into vendor/ffmpeg's Android.bp.
# Only the decoders of the panel's video decoders (H.264, MPEG-2 and VP8 on
# the VPU, HEVC on the HEVC decoder) and their V4L2 Request hwaccels, in
# libavcodec and libavutil.
#
# Usage: configure-android.sh
#
# Runs on the host, from the aosp folder, after a build of the tree, whose
# out/ has Soong's NDK sysroot, bionic's start files and libdrm.so:
#
#   tools/ffmpeg/configure-android.sh && tools/ffmpeg/gen-android-bp.py

set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
T=$(cd "$HERE/../.." && pwd)/${TREE:-aosptree17}
FFMPEG=$T/vendor/ffmpeg
UDEV=$T/external/libudev-zero
OUT=$T/out/ffmpeg-android
LLVM=$(ls -d "$T"/prebuilts/clang/host/linux-x86/clang-r* | sort -V | tail -1)/bin
NDK=$T/out/soong/ndk/sysroot
BIONIC=$T/out/soong/.intermediates/bionic/libc
LIBDRM=$T/out/target/product/nspanel/vendor/lib64/libdrm.so
API=34

rm -rf "$OUT"
SYS=$OUT/sysroot
LIB=$SYS/usr/lib/aarch64-linux-android/$API
mkdir -p "$LIB" "$OUT/deps/lib" "$OUT/deps/include" "$OUT/deps/pkgconfig" "$OUT/build"
ln -s "$NDK/usr/include" "$SYS/usr/include"
cp "$NDK/usr/lib/aarch64-linux-android/$API/"{libc.so,libm.so,libdl.so,liblog.so} "$LIB/"
cp "$BIONIC/crtbegin_dynamic/android_arm64_armv8-a_cortex-a53_apex$API/crtbegin_dynamic.o" \
   "$BIONIC/crtend_android/android_arm64_armv8-a_cortex-a53_apex$API/crtend_android.o" "$LIB/"
CC="$LLVM/clang --target=aarch64-linux-android$API --sysroot=$SYS"

# libudev-zero (AOSP builds it for the tree) and libdrm, for
# configure's checks and the test build.
for f in udev udev_device udev_enumerate udev_list udev_monitor; do
    $CC -std=c99 -fPIC -D_XOPEN_SOURCE=700 -DUSB_IDS_PATH='""' -c "$UDEV/$f.c" \
        -o "$OUT/deps/$f.o"
done
"$LLVM/llvm-ar" rc "$OUT/deps/lib/libudev.a" "$OUT"/deps/*.o
cp "$UDEV/udev.h" "$OUT/deps/include/libudev.h"
cp "$LIBDRM" "$OUT/deps/lib/libdrm.so"
cat > "$OUT/deps/pkgconfig/libudev.pc" <<PC
Name: libudev
Description: libudev-zero
Version: 251
Libs: -L$OUT/deps/lib -l:libudev.a
Cflags: -I$OUT/deps/include
PC
cat > "$OUT/deps/pkgconfig/libdrm.pc" <<PC
Name: libdrm
Description: libdrm
Version: 2.4.125
Libs: -L$OUT/deps/lib -ldrm
Cflags: -I$T/external/libdrm -I$T/external/libdrm/include/drm
PC

cd "$OUT/build"
PKG_CONFIG_LIBDIR="$OUT/deps/pkgconfig" "$FFMPEG/configure" \
    --target-os=android --arch=aarch64 --cpu=cortex-a35 --enable-cross-compile \
    --cc="$CC" --ar="$LLVM/llvm-ar" --nm="$LLVM/llvm-nm" \
    --ranlib="$LLVM/llvm-ranlib" --strip="$LLVM/llvm-strip" --pkg-config=pkg-config \
    --extra-cflags="-include $HERE/v4l2-compat.h" \
    --extra-ldflags="-Wl,--allow-shlib-undefined" \
    --disable-everything --disable-programs --disable-doc --disable-avformat \
    --disable-avfilter --disable-avdevice --disable-swscale --disable-swresample \
    --disable-network --disable-mediacodec --disable-jni --disable-vulkan \
    --disable-v4l2-m2m --enable-pic \
    --enable-libdrm --enable-libudev --enable-v4l2-request \
    --enable-decoder=h264,hevc,mpeg2video,vp8 \
    --enable-hwaccel=h264_v4l2request,hevc_v4l2request,mpeg2_v4l2request,vp8_v4l2request \
    --enable-parser=h264,hevc,mpegvideo,vp8 \
    > configure.log 2>&1 || { tail -20 configure.log; exit 1; }
make -j"$(nproc)" > make.log 2>&1 || { grep -E 'error' make.log | head -20; exit 1; }
echo "configured and built in $OUT/build"
