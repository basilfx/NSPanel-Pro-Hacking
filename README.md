# NSPanel Pro Hacking

  * [Status](#status)
  * [How it works](#how-it-works)
  * [Requirements](#requirements)
  * [Backing up](#backing-up)
  * [Building](#building)
  * [Flashing](#flashing)
  * [First boot](#first-boot)
  * [Rolling back](#rolling-back)
  * [Known issues](#known-issues)
  * [Sources](#sources)
  * [License](#license)
  * [Safety](#safety)
  * [Disclaimer](#disclaimer)

## Introduction

Android 11 for the [Sonoff NSPanel Pro][nspanel-pro] (Gen 1), which ships
with Android 8.1 and has no official upgrade. Android 11 brings, among other
things, a system-wide dark theme with a schedule and support for recent
versions of the Android System WebView, which is what a Home Assistant
dashboard runs in.

Adding support for Android 11 brings it more on-par with the NSPanel Pro
Gen 2, which ships with a similar CPU and equal RAM, but with Android 11.

<p>
    <img src="docs/launcher.png" alt="Launcher" width="240">
    <img src="docs/quick-settings.png" alt="Quick settings" width="240">
    <img src="docs/android-version.png" alt="Android version" width="240">
</p>

This repository contains scripts to back up the panel and to build a system
image from phh's generic Android 11 image ([GSI][gsi]). It does not
distribute images: you build your own, using a few files from the backup of
your own panel.

## Status

Tested on one NSPanel Pro 86 (NSPanel86PW/NSPanel86PB, Rockchip PX30, 2 GB
RAM, 480x480 display) running the stock Android 8.1 build of 2023-05-09
(`rockchip/px30_evb/px30_evb:8.1.0/OPM8.190605.003/090352`). Other models,
such as the NSPanel Pro 120 and the NSPanel Pro Gen 2, use different
hardware and are not supported, albeit their hardware is similar.

Working:

* Booting, also repeatedly, and running for hours without crashes.
* Display and touch.
* Wi-Fi, and adb over USB and over the network.
* Home Assistant Companion with Android System WebView 159.
* Software media codecs. The hardware codec service runs as well.
* The dark theme schedule (Settings, Display, Dark theme).
* The light and proximity sensors (Android detects both).

Not tested:

* Bluetooth, audio playback and the microphone.
* Hardware video decoding (it does play webcam streams).

Not supported:

* Zigbee. The Silicon Labs host stack of the stock firmware is not started
  because I do not think a device like this should also be your Zigbee
  router. Change the build script if you want it enabled.

## How it works
The NSPanel Pro is a [Project Treble][treble] device: the hardware support
lives in the vendor partition, separate from the Android framework in the
system partition. Only the system partition is replaced. The bootloader,
kernel (4.4) and vendor partition stay stock.

The base is phh's [AOSP 11 v313][phh] A-only GSI, which supports
Android 8.1 vendor partitions and boots from the vendor's own Android 8.1
`init`. Android 11 is the last version that this can work for: Android 12
drops support for Android 8.x vendor partitions, and requires BPF support,
which Android [only enables][bpf-utils] on kernel 4.9 and later.

[scripts/build-image.sh](scripts/build-image.sh) adapts the GSI to the panel:

* Removes the VNDK 26 and 28 APEXes, which the panel does not use (its
  vendor partition targets VNDK 27). Otherwise the image does not fit in the
  1.5 GiB system partition.
* Installs a boot script that runs the stock `clean_vendor_storage` tool 30
  seconds after boot. It resets a boot counter in Rockchip's vendor storage.
  Without it, the disaster recovery of the stock firmware starts after a
  few boots, which [resets the panel][blakadder-secrets] to the firmware in
  its recovery partition.
* Starts adbd from the ramdisk's own USB scripts, once `/dev/usb-ffs/adb` is
  mounted. phh's GSI starts it earlier, so neither USB nor network adb came
  up.
* Reports mains power and a full battery to the battery service. The panel
  has no battery, which makes SystemUI [crash-loop][battery-meter] and stops
  "Stay awake" from working. The order matters: a present battery at 0% that
  is not charging makes Android [shut down][battery-shutdown] the panel.
* Inlines the `@include` lines of `mediacodec.policy`, because the vendor's
  hardware codec service cannot parse them. Media clients wait for that
  service forever if it does not run.
* Lets the software codecs use ashmem instead of ION, using the
  `debug.stagefright.c2-poolmask` [property][c2-poolmask]. The panel has no
  `/dev/ion`, which crashes `system_server` on the first sound it plays.
* Drops the `CONFIG_DEVMEM` requirement from the compatibility matrix for
  Android 8.1 vendors. The kernel has it enabled, which shows "There's an
  internal problem with your device" on every boot.
* Gives `gpuservice` a numeric user ID and removes `incidentd`, `llkd` and
  phh's OnePlus alert slider service. The vendor's `init` does not know their
  users, so they would crash-loop.
* Hides the boot control and modem HALs that the vendor manifest declares,
  but that the panel does not have. Their clients wait for them forever,
  which also blocks the rest of phh's boot script.
* Removes apps that a wall panel has no use for, such as the dialer,
  messaging, camera, gallery, NFC and printing.

## Requirements

* A NSPanel Pro (Gen 1), with adb access as root. The stock firmware is a
  `userdebug` build, which allows `adb root`. See the
  [root access guide][pa-root] of Panel Assistant and the
  [sideloading guide][blakadder-sideload] of blakadder for gaining adb
  access.
* A computer running Linux with `adb`, [`rkdeveloptool`][rkdeveloptool],
  e2fsprogs, Python 3 and `xz`. On Debian and Ubuntu:

  ```sh
  sudo apt install adb rkdeveloptool e2fsprogs python3 xz-utils
  ```

* A USB data cable and a screwdriver, to connect the panel's internal USB
  port.

## Backing up

Make a full backup first. It is needed to build the image and to roll back,
and it contains data that cannot be restored any other way, such as the
licence and MAC addresses in Rockchip's vendor storage:

```sh
adb root
scripts/backup-panel.sh backup
```

The script only reads from the panel. It streams every partition, and the
areas before the first and after the last partition, with
`adb exec-out dd`, and compares each file with a SHA-256 checksum computed
on the panel. Copies of partitions that are mounted read-write (`userdata`,
`cache`, `metadata` and `oem`) are snapshots of a running system, so their
checksums may differ. The backup takes about 45 minutes over Wi-Fi.

Keep the backup somewhere safe. It contains personal data and the identity
of the panel.

## Building
Download phh's AOSP 11 v313 image, and decompress it:

```sh
wget https://github.com/phhusson/treble_experimentations/releases/download/\
v313/system-roar-arm64-aonly-vanilla.img.xz
xz -d system-roar-arm64-aonly-vanilla.img.xz
```

Then build the system image, using the backup from the previous step:

```sh
scripts/build-image.sh system-roar-arm64-aonly-vanilla.img backup system.img
```

The script needs no root. It checks that the GSI is the expected one
(SHA-256 `36ab2cb8c89a475b0320ba48013dcd2233730f06ded8c8256532c8c1ceafb32a`
after decompression), takes `clean_vendor_storage` and the vendor manifest
from the backup, and writes `system.img`, which has exactly the size of the
system partition (1610612736 bytes). The files that it adds are in
[overlay/](overlay/), relative to `/system`.

## Flashing

The panel is flashed over USB, using the Rockusb mode of its bootloader.
This requires opening the panel to reach its internal USB port.

### Opening the panel

These steps are from blakadder's [sideloading guide][blakadder-sideload],
which also has photos of each step:

1. Remove the panel from its base.
2. Unscrew the two screws on the back, and carefully pry away the back plate.
3. Unscrew the small screws that hold the board.
4. Remove the tape from the touch panel connector, disconnect it, and lift
   the board.
5. Connect a USB data cable from the computer to the OTG port.

### Writing the image
Put the panel in Rockusb mode from Android, and check that `rkdeveloptool`
sees it in Loader mode:

```sh
adb reboot loader
rkdeveloptool list
```

If that does not work, disconnect the USB cable, hold the BOOT button on
the board and reconnect.

Check the partition table. The system partition must start at sector
1359872 and be 1610612736 bytes, and the userdata partition must start at
sector 7981056. The backup has the same information in
`info/partition-sectors.txt`.

```sh
rkdeveloptool list-partitions
```

Create an empty userdata image. The data of Android 8.1 cannot be used by
Android 11. The `mke2fs` defaults of recent e2fsprogs enable features that
kernel 4.4 cannot mount, so the features of the stock filesystem are given
explicitly:

```sh
mke2fs -t ext4 -b 4096 -L userdata -E root_owner=0:0 -O none,has_journal,\
ext_attr,resize_inode,dir_index,filetype,extent,64bit,flex_bg,sparse_super,\
large_file,huge_file,uninit_bg,dir_nlink,extra_isize userdata.img 911099
```

Write both images, read the system partition back to verify it, and reboot:

```sh
rkdeveloptool write 1359872 system.img
rkdeveloptool read 1359872 1610612736 readback.img
cmp system.img readback.img
rkdeveloptool write 7981056 userdata.img
rkdeveloptool reboot
```

The `rkdeveloptool` of Debian and Ubuntu is Pine64's fork, of which `read`
takes the length in bytes. The original version from Rockchip names the
commands `wl` and `rl`, and `rl` takes the length in sectors.

Writing userdata takes a few minutes, because the whole image is written,
including the empty space. Later updates only need the system partition.

The bootloader also offers fastboot (`adb reboot fastboot`), but it reports
partition sizes in sectors instead of bytes. Never use `fastboot -w` or
`fastboot format`, as they would create a filesystem of a few megabytes.

### Closing the panel

Reassemble the panel in reverse order. Make sure that the light and
proximity sensor is mounted correctly, as blakadder points out.

## First boot
The first boot takes a few minutes, but if it does not, power cycle it and
try again. Wi-Fi was reset together with userdata, so use adb over USB until
Wi-Fi is configured again:

```sh
adb shell cmd wifi connect-network "<ssid>" wpa2 "<password>"
```

Android 11 uses a random MAC address for each Wi-Fi network, so the panel
probably gets another IP address. To keep the old one, set Privacy to "Use
device MAC" in the settings of the network.

Check that the boot counter is reset, before rebooting the panel more than
once. About 30 seconds after boot, Rockchip's vendor storage must be written
to:

```sh
adb logcat -d | grep 'ioctlcmd=7602'
```

The panel has no power button, and Android does not wake the screen when it
is touched. To keep the screen on and disable the lock screen:

```sh
adb shell settings put global stay_on_while_plugged_in 1
adb shell locksettings set-disabled true
```

The image does not include a browser or an app store. Install apps with
`adb install`. For a Home Assistant dashboard, install the Home Assistant
Companion app and a recent [Android System WebView][wv] (select it in
the developer options). Compiling the apps ahead of time makes them
noticeably faster on the four Cortex-A35 cores:

```sh
adb shell cmd package compile -m speed -f com.android.systemui
adb shell cmd package compile -m speed -f com.google.android.webview
```

Animations, such as animated weather icons on a dashboard, make the
WebView redraw every frame. On this panel, that uses most of the CPU and
heats it up to its first thermal trip point.

## Rolling back

This was not necessary in my case, so this has not been tested.

Write the system and userdata partitions from the backup, the same way as
the new images:

```sh
adb reboot loader
rkdeveloptool write 1359872 backup/partitions/system.img
rkdeveloptool write 7981056 backup/partitions/userdata.img
rkdeveloptool reboot
```

The userdata copy of the backup is a snapshot of a running system. Android
replays its journal when it mounts it.

## Known issues

* adb listens on port 5555 without authentication, like it does in the
  stock firmware (`service.adb.tcp.port` and `ro.adb.secure` are set by the
  vendor partition and phh's GSI). Anyone on the network has root access.
* The GSI is from 2021 (security patch level 2021-10-01), and is no longer
  maintained.
* The kernel logs a transmit timeout for `eth0` at boot. The SoC has an
  Ethernet controller, but the panel has no Ethernet port.

## Sources

This project builds on the work and research of others:

* [phhusson/treble_experimentations][phh], for the GSI.
* [phhusson/sas-creator][sas-creator], which made the A-only image that
  boots with the Android 8.1 `init`.
* [Panel Assistant][pa-nspanel], for documenting the NSPanel Pro firmware,
  hardware and root access.
* [blakadder][blakadder-secrets], for the sideloading and disassembly guide
  and the notes on the stock firmware.
* [seaky/nspanel_pro_tools_apk][seaky-tools], for the NSPanel Pro tools.
* [rkdeveloptool][rkdeveloptool], for flashing over Rockusb.

## License

The scripts and files in this repository are licensed under the MIT license,
see [LICENSE.md](LICENSE.md).

The GSI and the components of Android keep their own licenses. Files of the
stock firmware are taken from the backup of your own panel and are not part
of this repository.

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
[gsi]: https://source.android.com/docs/core/tests/vts/gsi
[treble]: https://source.android.com/docs/core/architecture
[phh]: https://github.com/phhusson/treble_experimentations/releases/tag/v313
[sas-creator]: https://github.com/phhusson/sas-creator
[bpf-utils]: https://cs.android.com/search?q=getUncachedBpfSupportLevel
[battery-meter]: https://cs.android.com/search?q=setPercentTextAtCurrentLevel
[battery-shutdown]: https://cs.android.com/search?q=shouldShutdownLocked
[c2-poolmask]: https://cs.android.com/search?q=GetCodec2PoolMask
[pa-root]: https://panel-assistant.io/hardware/guides/root-access/
[pa-nspanel]: https://panel-assistant.io/hardware/panels/sonoff/
[blakadder-sideload]: https://blakadder.com/nspanel-pro-sideload/
[blakadder-secrets]: https://blakadder.com/nspanel-pro-secrets/
[seaky-tools]: https://github.com/seaky/nspanel_pro_tools_apk
[rkdeveloptool]: https://github.com/rockchip-linux/rkdeveloptool
[wv]: https://play.google.com/store/apps/details?id=com.google.android.webview
