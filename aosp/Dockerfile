# Build environment for AOSP 17 for the NSPanel Pro 86P: Ubuntu 22.04 with
# the packages that AOSP's build needs, and Google's repo.
FROM docker.io/library/ubuntu:22.04

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
        git-core gnupg flex bison build-essential zip curl zlib1g-dev \
        gcc-multilib g++-multilib libc6-dev-i386 lib32ncurses5-dev \
        x11proto-core-dev libx11-dev lib32z1-dev libgl1-mesa-dev \
        libxml2-utils xsltproc unzip fontconfig \
        swig libssl-dev device-tree-compiler mtools git gettext libncurses5 \
        libgmp-dev libmpc-dev cpio rsync dosfstools kmod gdisk lz4 cmake \
        libglib2.0-dev git-lfs libgnutls28-dev \
        python3-pip pkg-config python3-dev ninja-build \
        python-is-python3 wget ca-certificates locales \
    && rm -rf /var/lib/apt/lists/* \
    && locale-gen en_US.UTF-8
# Mesa's Panfrost compiles internal shaders from OpenCL C at build time, with
# host tools (mesa_clc, vtn_bindgen2, panfrost_compile) that need LLVM, its
# libclc and the SPIR-V translator of the same version (build-mesa-host.sh).
RUN apt-get update && apt-get install -y --no-install-recommends \
        llvm-15-dev libclang-15-dev libclang-cpp15-dev libclc-15-dev \
        libllvmspirvlib-15-dev libdrm-dev \
    && rm -rf /var/lib/apt/lists/*
# Mesa needs SPIRV-Tools 2024.1 or newer; Ubuntu 22.04 has 2022.2.
ARG SPIRV_SDK=vulkan-sdk-1.4.309.0
RUN git clone -q --depth=1 -b $SPIRV_SDK \
        https://github.com/KhronosGroup/SPIRV-Headers /tmp/spirv-headers \
    && git clone -q --depth=1 -b $SPIRV_SDK \
        https://github.com/KhronosGroup/SPIRV-Tools /tmp/spirv-tools \
    && cmake -S /tmp/spirv-tools -B /tmp/spirv-tools/build -G Ninja \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/opt/spirv-tools \
        -DSPIRV-Headers_SOURCE_DIR=/tmp/spirv-headers \
        -DSPIRV_SKIP_TESTS=ON -DSPIRV_SKIP_EXECUTABLES=ON -DSPIRV_WERROR=OFF \
    && ninja -C /tmp/spirv-tools/build install \
    && rm -rf /tmp/spirv-headers /tmp/spirv-tools
RUN pip3 install --no-cache-dir mako jinja2 ply pyyaml pyelftools meson \
        packaging
RUN curl -fsSL https://storage.googleapis.com/git-repo-downloads/repo \
        -o /usr/local/bin/repo && chmod 755 /usr/local/bin/repo
ENV LANG=en_US.UTF-8 USER=builder
