#!/usr/bin/env bash

# Build the host tools of Mesa's Panfrost (mesa_clc, vtn_bindgen2,
# panfrost_compile), which compile its internal shaders from OpenCL C at build
# time, and write a Meson native file for them. The Android build of Mesa
# (its android/Android.mk) then needs no LLVM (-Dmesa-clc=system
# -Dprecomp-compiler=system, BoardConfig.mk).
#
# Usage: build-mesa-host.sh
#
# Runs inside the nspanel-aosp container, from build.sh, with LLVM 15 and its
# libclc and SPIR-V translator from Ubuntu 22.04, and SPIRV-Tools built into
# the image (/opt/spirv-tools).

set -e

TREE=${TREE:-aosptree17}
MESA=$PWD/$TREE/vendor/mesa3d
HOST=$PWD/$TREE/out/mesa-host
LLVM=/usr/lib/llvm-15
# For meson setup, and for meson regenerating the build files from ninja (after
# a new image, for example).
export PKG_CONFIG_PATH=/opt/spirv-tools/lib/pkgconfig:$LLVM/lib/pkgconfig

mkdir -p "$HOST"
# Meson cannot regenerate a build folder whose sources moved (the tree at
# another path, or mounted elsewhere in the container): start over.
if [ "$(cat "$HOST/source" 2>/dev/null)" != "$MESA" ]; then
    rm -rf "$HOST/build"
    echo "$MESA" > "$HOST/source"
fi
cat > "$HOST/llvm.ini" <<EOF
[binaries]
llvm-config = '$LLVM/bin/llvm-config'
EOF

echo "[mesa-host] building host tools ($(cat "$MESA/VERSION"))"
if [ ! -f "$HOST/build/build.ninja" ]; then
    meson setup "$HOST/build" "$MESA" \
        --native-file "$HOST/llvm.ini" \
        -Dbuildtype=release \
        -Dplatforms= -Dglx=disabled -Degl=disabled -Dgbm=disabled \
        -Dgles1=disabled -Dgles2=disabled \
        -Dgallium-drivers=panfrost -Dvulkan-drivers= \
        -Dmesa-clc=enabled -Dprecomp-compiler=enabled \
        -Dllvm=enabled -Dshared-llvm=enabled \
        -Dvalgrind=disabled -Dlibunwind=disabled -Dzstd=disabled \
        -Dxmlconfig=disabled
fi
ninja -C "$HOST/build" \
    src/compiler/clc/mesa_clc \
    src/compiler/spirv/vtn_bindgen2 \
    src/panfrost/clc/panfrost_compile

cat > "$HOST/native.ini" <<EOF
[binaries]
mesa_clc = '$HOST/build/src/compiler/clc/mesa_clc'
vtn_bindgen2 = '$HOST/build/src/compiler/spirv/vtn_bindgen2'
panfrost_compile = '$HOST/build/src/panfrost/clc/panfrost_compile'
EOF
echo "[mesa-host] done"
