# Build environment for the Android common kernel (android17-6.18), and for
# packing boot images (aosp/repack-boot-v0.sh): LLVM and Rust, which its
# ashmem and binder drivers are written in, pahole for the kernel's BPF type
# information (BTF), and debugfs for the Bluetooth firmware in the backup.
# The versions follow the kernel's build.config.constants (rustc 1.91.1,
# LLVM 21); the Android-patched rustc is replaced by upstream's.
FROM docker.io/library/debian:trixie

RUN apt-get update && apt-get install -y --no-install-recommends \
        bc bison ca-certificates cpio curl device-tree-compiler e2fsprogs \
        file flex gcc git gnupg kmod libc6-dev libdw-dev libelf-dev \
        libssl-dev make pahole python3 xz-utils \
    && rm -rf /var/lib/apt/lists/*

ARG LLVM=21
RUN curl -fsSL https://apt.llvm.org/llvm-snapshot.gpg.key \
        -o /etc/apt/trusted.gpg.d/apt.llvm.org.asc \
    && echo "deb http://apt.llvm.org/trixie/ llvm-toolchain-trixie-${LLVM} main" \
        > /etc/apt/sources.list.d/llvm.list \
    && apt-get update && apt-get install -y --no-install-recommends \
        clang-${LLVM} libclang-${LLVM}-dev lld-${LLVM} llvm-${LLVM} \
    && rm -rf /var/lib/apt/lists/*
ENV PATH=/usr/lib/llvm-${LLVM}/bin:$PATH \
    LIBCLANG_PATH=/usr/lib/llvm-${LLVM}/lib

ENV RUSTUP_HOME=/opt/rustup CARGO_HOME=/opt/cargo
ENV PATH=/opt/cargo/bin:$PATH
RUN curl -fsSL https://sh.rustup.rs | sh -s -- -y --profile minimal \
        --default-toolchain 1.91.1 --component rust-src,rustfmt \
    && cargo install --locked --version 0.71.1 bindgen-cli \
    && rm -rf /opt/cargo/registry
