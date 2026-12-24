# Android

  * [Building](#building)
  * [Device tree](#device-tree)
  * [Patches](#patches)
  * [FFmpeg](#ffmpeg)

The panel runs AOSP 17 (`android-17.0.0_r2`, release configuration `cp4a`),
built for a device named `nspanel`. It is a `userdebug` build, so adb has
root access for the keys that you allow. Everything is in [aosp](../aosp).

AOSP builds Android's partitions into a `super.img` of 1 GiB, and builds the
ramdisks. The stock bootloader only starts boot images of version 0, while
AOSP 17 builds its ramdisks for version 4, so the boot images are packed
afterwards with the kernel (see [kernel.md](kernel.md)).

## Building

The build runs in a container. Fetching AOSP and the first build take hours,
and about 260 GiB of disk space. From the `aosp` folder:

```sh
podman build -t nspanel-aosp .
podman run --rm --userns=keep-id -v "$PWD":/aosp -e HOME=/aosp/.home \
    -w /aosp nspanel-aosp ./unfold_aosp.sh
```

[unfold_aosp.sh](../aosp/unfold_aosp.sh) fetches AOSP into `aosptree17`
with the projects of [manifests/nspanel.xml](../aosp/manifests/nspanel.xml)
(Mesa and FFmpeg), and applies the patches of
[patches-aosp](../aosp/patches-aosp).

adb only accepts the keys in `device-nspanel/adb_keys`, and keys that you
allow on the panel's screen. That file is not part of the repository. Before
building, add the public key of each computer that you use adb from, one per
line:

```sh
cat ~/.android/adbkey.pub >> device-nspanel/adb_keys
```

Then build Android:

```sh
podman run --rm --userns=keep-id -v "$PWD":/aosp -e HOME=/aosp/.home \
    -w /aosp nspanel-aosp ./build.sh
```

[build.sh](../aosp/build.sh) builds Mesa's host tools first, copies the
device tree into the AOSP tree, and builds the images in
`aosptree17/out/target/product/nspanel`: `super.img` (raw, 1 GiB),
`init_boot.img` and `vendor_boot.img`. After the first build, a change in
the device tree builds in a few minutes. The build depends on the absolute
path of the tree, so always mount it at the same place. A tree that has
moved builds again from scratch.

Finally, with the kernel built, pack the boot images. From the root of the
repository:

```sh
podman run --rm -v "$PWD":/work -w /work nspanel-ack aosp/repack-boot-v0.sh
```

[repack-boot-v0.sh](../aosp/repack-boot-v0.sh) writes two boot images to
`aosp/out`, with `SHA256SUMS` for them and `super.img`:

* `boot-v0.img`, for the `boot` partition: Android from `super`.
* `boot-v0-stback.img`, for the `recovery` partition: Android from
  `stback`, for a trial of a new version (see [updating.md](updating.md)).

Both have the same kernel, device tree and ramdisks. Install them as
described in [installing.md](installing.md).

## Device tree

The device tree is [device-nspanel](../aosp/device-nspanel). The comments in
its files explain each part. In short:

* `BoardConfig.mk`, `device.mk` and `nspanel.mk` define the device: 64-bit
  only, no telephony or camera, the parts of AOSP that a wall panel uses,
  apps compiled ahead of time, no blur behind the notification shade, and adb
  over the network for known keys.
* `fstab.nspanel`: Android's partitions in `super` (EROFS), `/metadata` and
  `/data` (ext4, formatted at the first boot, not encrypted), and compressed
  swap in RAM.
* `init` and `ueventd.rc`: the panel never suspends, the USB port is an adb
  gadget, the serial console gets no shell, and the HALs get their
  permissions.
* `sepolicy`: the SELinux policy of the HALs and apps (`vendor`), and of the
  property through which the approach app passes the proximity sensor's
  sensitivity to the sensors HAL (`system_ext`). SELinux enforces.
* `overlays`: the display's refresh rate, the navigation bar, the adaptive
  brightness curve, the dark theme schedule, settings defaults, Google's
  WebView as an alternative to AOSP's, and no battery in SystemUI and
  Settings.
* `audio`: AOSP's example audio HAL plays to the RK817 codec, and records
  the two microphones from the PDM interface, with echo cancellation and
  noise suppression. `nspanel-audio` sets up the speaker at boot.
* `health`: mains power, no battery.
* `power`: AOSP's example power HAL, with a CPU and GPU boost while the
  panel is touched.
* `sensors`: AOSP's example sensors HAL with the light and proximity sensor
  (see [features.md](features.md)).
* `media`: a Codec2 service with FFmpeg and the V4L2 Request API, for the
  video decoders: H.264, MPEG-2 and VP8 on the VPU up to 1920x1088, and HEVC
  up to 1920 pixels wide. Larger videos are decoded in software, by FFmpeg
  on all four cores.
* `approach`, `location` and `home`: apps for waking up on approach and the
  night mode, with their settings in Settings, Display, the location for the
  dark theme, and the home screen (see [features.md](features.md)).
* `input`, `wifi`, `vintf`, `permissions` and `sysconfig`: the touchscreen
  waking the screen, Wi-Fi's configuration, the HAL manifests, the feature
  declarations, and the apps of AOSP that are left out.

For graphics, the panel uses Mesa's open-source Panfrost driver (OpenGL ES
3.1), drm_hwcomposer for the display, and minigbm for buffers. drm_hwcomposer
and minigbm are patched, and Mesa is an unpatched release of upstream Mesa.

## Patches

[patches-aosp](../aosp/patches-aosp) holds the patches of AOSP projects:

* `external/drm_hwcomposer`: treats the default colorspace as BT.709 when
  comparing layers. Without it, the status bar next to an app made the GPU
  compose every frame.
* `external/libudev-zero`: builds libudev-zero for vendor code too, which
  FFmpeg uses to find the video decoders.
* `external/minigbm`: builds the gralloc library with the Rockchip backend,
  which allocates with the GEM ioctls of the kernel's Rockchip driver.
* `frameworks/base`: hides the battery in SystemUI when the device has none,
  and applies an automatic dark theme at once. Android otherwise waits for
  the screen to turn off, which on the panel does not happen by day.
* `hardware/interfaces`: lets the example audio HAL record the microphones
  from another ALSA card than it plays to, with echo cancellation and noise
  suppression (WebRTC).
* `packages/apps/Launcher3`: counts a square display as portrait, so that
  the hotseat is not under the navigation bar.
* `vendor/ffmpeg`: an `Android.bp` for the decoders that the Codec2 service
  uses, cached decoded frames, and HEVC.

The patches that add a `config_` or `ro.vendor.` option change nothing
unless a device sets it.

## FFmpeg

FFmpeg has no Android build files. Two scripts in
[tools/ffmpeg](../aosp/tools/ffmpeg) write the `Android.bp` in its patch.
The first configures FFmpeg for the panel and builds it once with the tree's
compiler, and the second turns what it compiled into an `Android.bp`. To
update FFmpeg, run them from the `aosp` folder after a build of the tree:

```sh
tools/ffmpeg/configure-android.sh
tools/ffmpeg/gen-android-bp.py
```

Then commit the result in `aosptree17/vendor/ffmpeg`, and update the patch
in `patches-aosp/vendor/ffmpeg`.
