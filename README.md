# NSPanel Pro Hacking

  * [Introduction](#introduction)
  * [Status](#status)
  * [Performance](#performance)
  * [How it works](#how-it-works)
  * [Documentation](#documentation)
  * [Requirements](#requirements)
  * [Sources](#sources)
  * [License](#license)
  * [Safety](#safety)
  * [Disclaimer](#disclaimer)

## Introduction

Android 17 for the [Sonoff NSPanel Pro][nspanel-pro] (Gen 1), which ships
with Android 8.1 and has no official upgrade. Android 17 is built from the
Android Open Source Project ([AOSP][aosp]), with a recent Linux kernel and
open-source graphics instead of the vendor's drivers.

The panel keeps its stock bootloader, but the installation changes its
partition layout. It merges the stock `kernel` and `boot` partitions, and
renames `system` (see [How it works](#how-it-works)). To go back to the stock
firmware, or to repair an installation that does not boot, you have to open
the panel and use its USB port or its serial console (UART). Once installed,
the panel is updated over Wi-Fi, so it can stay in the wall.

<p>
    <img src="docs/app-list.png" alt="App list" width="240">
    <img src="docs/quick-settings.png" alt="Quick settings" width="240">
    <img src="docs/android-version.png" alt="Android version" width="240">
</p>

<p>
    <img src="docs/dark-theme.png" alt="Dark theme" width="240">
    <img src="docs/screen-on-approach.png" alt="Screen on approach settings" width="240">
</p>

This repository contains the kernel configuration and patches, the AOSP
device tree and patches, and the scripts to build, install and update it. It
does not distribute images, so you build your own.

The earlier approach runs phh's generic Android 11 image on the stock kernel
and vendor partition. It is on the [legacy][legacy] branch, and it is the
safer choice, because it only replaces the system partition and leaves the
partition layout alone.

## Status

Tested on one NSPanel Pro 86 (NSPanel86PW/NSPanel86PB, Rockchip PX30, 2 GiB
RAM, 480x480 display) with the stock bootloader. Other models, such as the
NSPanel Pro 120 and the NSPanel Pro Gen 2, use different hardware and are not
supported.

Working:

* Android 17 (`android-17.0.0_r2`), a `userdebug` build.
* Display at 60 Hz, touch, and OpenGL ES 3.1 on the GPU, with Mesa's
  open-source Panfrost driver instead of the vendor's Mali driver.
* Wi-Fi and Bluetooth (RTL8723DS).
* The speaker and the two microphones, with echo cancellation.
* Hardware video decoding of H.264, MPEG-2 and VP8 up to 1920x1088, and of
  HEVC up to 1920 pixels wide, for example for camera streams in Home
  Assistant.
* The light sensor (adaptive brightness) and the proximity sensor, which
  turns on the screen when someone walks up to the panel.
* A night mode, which turns the screen off while a mode that silences
  notifications is on, such as Sleeping on a schedule, or Do Not Disturb
  switched on by hand.
* The dark theme from sunset to sunrise.
* Home Assistant as the home screen.
* adb over Wi-Fi, for known keys only.
* Updates over Wi-Fi. Each new version boots once as a trial, and the panel
  returns to the old version if the trial fails.

Not supported:

* Zigbee. The Silicon Labs radio is not set up.

## Performance

Take these numbers as an indication of what to expect. Most of them depend on
what the panel runs: the Home Assistant dashboard, the versions of the Home
Assistant app and of the WebView that draws the dashboard, and any other
apps.

They were measured on one panel in the wall, with the Home Assistant app in
front, and vary a little between runs. The panel ran Android 17 (build
CP4A.261205.010 of `android-17.0.0_r2`), kernel 6.18.39, Mesa 26.3.2, Home
Assistant 2026.11.1 (minimal) and Google's WebView 160.0.8195.60. The scroll
test also ran with the WebView that AOSP comes with, 149.0.7827.5.

The scroll test swipes a Home Assistant dashboard 20 times up and 20 times
down, and reads the app's frame times with `dumpsys gfxinfo`. The Android 11
column is phh's generic image from the [legacy][legacy] branch, with the
stock kernel and Mali driver. It was measured with the same test on the same
panel, with the Home Assistant app and dashboard it had then. The two WebView
columns are Android 17, with five runs each.

| Scrolling               | Android 11 (legacy) | WebView 149  | WebView 160  |
|-------------------------|---------------------|--------------|--------------|
| Frames drawn per second | 20.9                | 38.8 to 40.1 | 39.5 to 39.8 |
| Frame time, p50         | 25 ms               | 13 to 14 ms  | 12 ms        |
| Frame time, p90         | 32 ms               | 15 to 24 ms  | 14 to 15 ms  |
| Frame time, p99         | 48 ms               | 18 to 32 ms  | 18 to 19 ms  |

WebView 149 is at its slowest in the first run after Home Assistant starts,
with a p90 of 21 to 24 ms. In the runs after that, its p90 is 15 ms.

The video test decodes clips of 10 seconds at 25 frames per second, as fast
as possible and to a surface, with the panel's hardware decoders and with
AOSP's software decoders. The clips are made with FFmpeg from a moving test
pattern with noise: H.264 at 2 Mbit/s (720p) and 4 Mbit/s (1080p), HEVC and
VP8 at 4 Mbit/s, and MPEG-2 at 8 Mbit/s. The last column is the CPU use while
playing at 25 frames per second, summed over the four cores and all
processes.

| Video          | Hardware | Software | CPU at 25 fps, hardware |
|----------------|----------|----------|-------------------------|
| H.264, 720p    | 131 fps  | 53 fps   | 0.8 cores               |
| H.264, 1080p   | 74 fps   | 27 fps   | 1.0 to 1.2 cores        |
| HEVC, 1080p    | 79 fps   | 34 fps   | 1.1 to 1.2 cores        |
| VP8, 1080p     | 32 fps   | 27 fps   | 1.1 cores               |
| MPEG-2, 1080p  | 89 fps   | -        | 1.1 cores               |

For comparison, the idle panel uses 0.1 core, and software decoding of 1080p
H.264 at 25 frames per second takes 2.4 cores. With hardware decoding, the
CPU still copies every decoded picture (see [docs/kernel.md](docs/kernel.md)).

Home Assistant appears 55 seconds after `adb reboot`. The kernel starts 5
seconds after the command. Counted from there, the boot animation ends after
32 seconds, and Home Assistant opens after about 46 seconds.

Android sees 1.9 GiB of memory. About four minutes after a boot, with Home
Assistant open, 1.0 GiB of it is available. The app takes 178 MiB, and its
WebView another 155 MiB.

## How it works

The NSPanel Pro has a Rockchip PX30 with a Mali-G31 GPU, and boots with
Rockchip's U-Boot 2017.09. The bootloader stays. It starts Android boot
images of version 0 from the `boot` partition, or once from the `recovery`
partition.

* The kernel is the [Android common kernel][ack] `android17-6.18`, with the
  board support of [WallView][wallview] (display, touch, Bluetooth, memory
  clock, thermal and watchdog fixes) and this project's own patches, for
  example for the video decoders, the microphones and the Bluetooth UART.
* Android is AOSP 17, built for a device named `nspanel`: Mesa (Panfrost)
  for the GPU, drm_hwcomposer for the display, minigbm for buffers, a
  Codec2 service with FFmpeg for the video decoders, and its own HALs for
  audio, sensors, health and power. A few AOSP projects are patched.
* The partition table of the stock firmware gets two changes: the `kernel`
  and `boot` partitions become one `boot` partition of 64 MiB, and `system`
  becomes `super`, which holds Android's partitions (`system`, `system_ext`,
  `product` and `vendor`, in EROFS). The stock firmware's unused `stback`
  partition holds a second copy, where a new version is tried before it
  replaces the first.
* The Bluetooth firmware is not in linux-firmware, so the build takes it from
  the backup of your own panel. The build uses nothing else from the stock
  firmware.

## Documentation

* [docs/kernel.md](docs/kernel.md): building the kernel, and what its patches
  do.
* [docs/aosp.md](docs/aosp.md): building Android, and the device tree.
* [docs/installing.md](docs/installing.md): backing up the panel, changing
  the partition table, and the first installation over USB.
* [docs/updating.md](docs/updating.md): updating over Wi-Fi, with a trial
  boot.
* [docs/features.md](docs/features.md): the sensors, waking up on approach,
  the night mode, the location for the dark theme, and the home screen.

## Requirements

* A NSPanel Pro (Gen 1), with adb access as root for the backup. The stock
  firmware is a `userdebug` build, which allows `adb root`. See the
  [root access guide][pa-root] of Panel Assistant and the
  [sideloading guide][blakadder-sideload] of blakadder for gaining adb
  access.
* A computer running Linux with Podman, `adb` and
  [`rkdeveloptool`][rkdeveloptool], and room for an AOSP build: about 260 GiB
  of disk space, and 64 GiB of RAM, as AOSP recommends.
* For the first installation, a USB data cable and a screwdriver, to connect
  the panel's internal USB port. Updates afterwards go over Wi-Fi.

## Sources

This project builds on the work and research of others:

* [WallView][wallview], for the panel's board support in the mainline
  kernel, including the device tree that this project builds on.
* The [Android Open Source Project][aosp] and the
  [Android common kernel][ack].
* [Mesa][mesa], [drm_hwcomposer][drm-hwcomposer] and [minigbm][minigbm], for
  graphics without the vendor's drivers.
* [Jonas Karlman's FFmpeg][ffmpeg-kwiboo], for the V4L2 Request API.
* [GloDroid][glodroid], for the Codec2 service by Michael Goffioul that the
  video decoding is based on, and the device trees this project started from.
* [Panel Assistant][pa-nspanel], for documenting the NSPanel Pro firmware,
  hardware and root access.
* [blakadder][blakadder-secrets], for the sideloading and disassembly guide
  and the notes on the stock firmware.
* [rkdeveloptool][rkdeveloptool], for flashing over Rockusb.

## License

The scripts and documentation in this repository are licensed under the MIT
license, see [LICENSE.md](LICENSE.md).

The device tree in `aosp/device-nspanel` is licensed under the Apache License
2.0, as AOSP is. Patches keep the license of the project they apply to: GPL
2.0 for the kernel patches, and each project's own license for the AOSP
patches.
Firmware is downloaded from linux-firmware or taken from the backup of your
own panel, and is not part of this repository.

## Safety

The panel is normally powered from mains. Once it is mounted in the wall, the
mains wiring is enclosed. Outside the wall you are exposed to mains voltage,
which can kill you. Always disconnect it from mains before opening or handling
the panel.

For on-bench powering, you can either power it via the USB port, or connect a
5V 1A power supply to the pins (the pinout is listed on the board). Never
connect mains and a bench supply at the same time. Mind the polarity, because
reversing it will damage the device.

## Disclaimer

This project is not affiliated with Sonoff, ITEAD or CoolKit.

Flashing the panel can make it unusable, and voids its warranty. Use this
information at your own risk.

[nspanel-pro]: https://sonoff.tech/products/sonoff-nspanel-pro
[aosp]: https://source.android.com
[ack]: https://android.googlesource.com/kernel/common
[legacy]: https://github.com/basilfx/NSPanel-Pro-Hacking/tree/legacy
[wallview]: https://github.com/bzumik1/wallview
[mesa]: https://mesa3d.org
[drm-hwcomposer]: https://gitlab.freedesktop.org/drm-hwcomposer/drm-hwcomposer
[minigbm]: https://chromium.googlesource.com/chromiumos/platform/minigbm
[ffmpeg-kwiboo]: https://github.com/Kwiboo/FFmpeg/tree/v4l2-request-n8.1
[glodroid]: https://github.com/GloDroid
[pa-root]: https://panel-assistant.io/hardware/guides/root-access/
[pa-nspanel]: https://panel-assistant.io/hardware/panels/sonoff/
[blakadder-sideload]: https://blakadder.com/nspanel-pro-sideload/
[blakadder-secrets]: https://blakadder.com/nspanel-pro-secrets/
[rkdeveloptool]: https://github.com/rockchip-linux/rkdeveloptool
