#!/usr/bin/env python3

# Writes vendor/ffmpeg's Android.bp, and in its android/ the files that
# FFmpeg's configure generates, from the build of configure-android.sh: the
# sources it compiled for libavutil and libavcodec, with FFmpeg's flags.
# Afterwards commit them in vendor/ffmpeg and update the patch in
# patches-aosp/vendor/ffmpeg.
#
# Usage: gen-android-bp.py

import os
import re
import shutil
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
TREE = os.path.join(os.path.dirname(os.path.dirname(HERE)),
                    os.environ.get("TREE", "aosptree17"))
FFMPEG = os.path.join(TREE, "vendor", "ffmpeg")
BUILD = os.path.join(TREE, "out", "ffmpeg-android", "build")

GENERATED = [
    "config.h",
    "config_components.h",
    "libavutil/avconfig.h",
    "libavutil/ffversion.h",
    "libavcodec/bsf_list.c",
    "libavcodec/codec_list.c",
    "libavcodec/parser_list.c",
]

# FFmpeg's preprocessor and code generation flags (its configure, for clang
# on aarch64), and its warnings; Soong adds the target's.
CFLAGS = [
    "-D_ISOC11_SOURCE",
    "-D_FILE_OFFSET_BITS=64",
    "-D_LARGEFILE_SOURCE",
    "-Dstrtod=avpriv_strtod",
    "-DPIC",
    "-DHAVE_AV_CONFIG_H",
    "-include v4l2-compat.h",
    "-O3",
    "-fomit-frame-pointer",
    "-fno-math-errno",
    "-fno-signed-zeros",
    "-Wno-bool-operation",
    "-Wno-char-subscripts",
    "-Wno-format-zero-length",
    "-Wno-implicit-const-int-float-conversion",
    "-Wno-parentheses",
    "-Wno-pointer-sign",
    "-Wno-switch",
    "-Wno-unused-const-variable",
    "-Wno-unused-parameter",
    "-Wno-sign-compare",
    "-Wno-missing-field-initializers",
    "-Wno-unused-function",
    "-Wno-unused-variable",
    "-Wno-deprecated-declarations",
    "-Werror=implicit-function-declaration",
    "-Werror=return-type",
]


def sources():
    """The sources that make compiled, per library."""
    srcs = {"libavutil": [], "libavcodec": []}
    with open(os.path.join(BUILD, "make.log")) as log:
        for line in log:
            m = re.match(r"^(CC|AS)\s+(\S+)\.o$", line)
            if not m:
                continue
            path = os.path.normpath(m.group(2))
            ext = ".c" if m.group(1) == "CC" else ".S"
            if not os.path.exists(os.path.join(FFMPEG, path + ext)):
                sys.exit("no source for " + path)
            lib = m.group(2).split("/")[0]
            srcs[lib].append(path + ext)
    return {lib: sorted(set(s)) for lib, s in srcs.items()}


def include_subdirs():
    """libavcodec's subdirectories whose objects FFmpeg compiles with
    libavcodec/ on the include path too (their Makefile's CPPFLAGS)."""
    subdirs = []
    base = os.path.join(FFMPEG, "libavcodec")
    for name in sorted(os.listdir(base)):
        makefile = os.path.join(base, name, "Makefile")
        if not os.path.isfile(makefile):
            continue
        rule = (r"^libavcodec/%s/%%\.o: CPPFLAGS \+= -I\$\(SRC_PATH\)/libavcodec/"
                % re.escape(name))
        with open(makefile) as f:
            if re.search(rule, f.read(), re.M):
                subdirs.append(name)
    return subdirs


def bp_list(items, indent):
    pad = " " * indent
    return "[\n" + "".join(f'{pad}    "{i}",\n' for i in items) + pad + "]"


def main():
    android = os.path.join(FFMPEG, "android")
    shutil.rmtree(android, ignore_errors=True)
    for name in GENERATED:
        os.makedirs(os.path.dirname(os.path.join(android, name)), exist_ok=True)
        shutil.copy(os.path.join(BUILD, name), os.path.join(android, name))
    shutil.copy(os.path.join(HERE, "v4l2-compat.h"), android)
    # Without the configure line, which holds paths of the machine that ran it.
    config = os.path.join(android, "config.h")
    with open(config) as f:
        text = f.read()
    text = re.sub(r'#define FFMPEG_CONFIGURATION ".*"',
                  '#define FFMPEG_CONFIGURATION "tools/ffmpeg/configure-android.sh"', text)
    with open(config, "w") as f:
        f.write(text)

    srcs = sources()
    # Each such subdirectory as a library of its own, with libavcodec/ on its
    # include path, inside libavcodec_nspanel.
    subdirs = {}
    for name in include_subdirs():
        prefix = f"libavcodec/{name}/"
        sub = [s for s in srcs["libavcodec"] if s.startswith(prefix)]
        if sub:
            subdirs[name] = sub
            srcs["libavcodec"] = [s for s in srcs["libavcodec"] if not s.startswith(prefix)]
    sublibs = "".join(f"""
// FFmpeg compiles libavcodec/{name}/ with libavcodec/ on the include path.
cc_library_static {{
    name: "libavcodec_nspanel_{name}",
    defaults: ["ffmpeg_nspanel_defaults"],
    cflags: ["-DBUILDING_avcodec"],
    local_include_dirs: ["libavcodec"],
    srcs: {bp_list(sub, 4)},
}}
""" for name, sub in subdirs.items())
    whole = bp_list([f"libavcodec_nspanel_{name}" for name in subdirs], 4)
    bp = f"""// FFmpeg's decoders of the NSPanel Pro's video decoders, a Hantro G1 (H.264,
// MPEG-2 and VP8) and an HEVC decoder (V4L2 Request API), as static libraries
// for the panel's Codec2 service (device/sonoff/nspanel/media). Written by
// tools/ffmpeg/gen-android-bp.py of the NSPanel build from a configured build
// (tools/ffmpeg/configure-android.sh); android/ holds what FFmpeg's configure
// generates, and v4l2-compat.h what bionic's copy of linux/videodev2.h lacks.

package {{
    default_applicable_licenses: ["vendor_ffmpeg_license"],
}}

license {{
    name: "vendor_ffmpeg_license",
    visibility: [":__subpackages__"],
    license_kinds: ["SPDX-license-identifier-LGPL-2.1"],
    license_text: ["COPYING.LGPLv2.1"],
}}

cc_defaults {{
    name: "ffmpeg_nspanel_defaults",
    vendor: true,
    c_std: "c17",
    local_include_dirs: [
        "android",
        ".",
    ],
    export_include_dirs: [
        "android",
        ".",
    ],
    cflags: {bp_list(CFLAGS, 4)},
    asflags: ["-DPIC"],
    shared_libs: ["libdrm"],
    export_shared_lib_headers: ["libdrm"],
}}

// With libudev-zero inside, with which hwcontext_v4l2request.c finds the
// decoder: users outside vendor/ may not name it.
cc_library_static {{
    name: "libavutil_nspanel",
    defaults: ["ffmpeg_nspanel_defaults"],
    cflags: ["-DBUILDING_avutil"],
    whole_static_libs: ["libudev-zero"],
    srcs: {bp_list(srcs["libavutil"], 4)},
}}

cc_library_static {{
    name: "libavcodec_nspanel",
    defaults: ["ffmpeg_nspanel_defaults"],
    cflags: ["-DBUILDING_avcodec"],
    whole_static_libs: {whole},
    srcs: {bp_list(srcs["libavcodec"], 4)},
}}
{sublibs}"""
    with open(os.path.join(FFMPEG, "Android.bp"), "w") as f:
        f.write(bp)
    print(f"wrote {FFMPEG}/Android.bp: {len(srcs['libavutil'])} libavutil and "
          f"{len(srcs['libavcodec']) + sum(len(s) for s in subdirs.values())} "
          f"libavcodec sources (apart: {', '.join(subdirs) or 'none'})")


if __name__ == "__main__":
    main()
