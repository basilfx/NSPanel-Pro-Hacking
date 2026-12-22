# Installing

  * [Backing up](#backing-up)
  * [Opening the panel](#opening-the-panel)
  * [Changing the partition table](#changing-the-partition-table)
  * [Writing the images](#writing-the-images)
  * [First boot](#first-boot)
  * [Closing the panel](#closing-the-panel)
  * [Going back to stock](#going-back-to-stock)

The first installation goes over USB, with the bootloader in Rockusb mode,
so you have to open the panel. Updates afterwards go over Wi-Fi (see
[updating.md](updating.md)).

Build the kernel and Android first (see [kernel.md](kernel.md) and
[aosp.md](aosp.md)), so that `aosp/out` holds the boot images. The kernel
build needs the backup for the Bluetooth firmware.

## Backing up

Make a full backup first, while the stock firmware still runs. It is needed
for the kernel build and to go back to stock, and it contains data that
cannot be restored any other way, such as the licence and MAC addresses in
Rockchip's vendor storage:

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

## Opening the panel

These steps are from blakadder's [sideloading guide][blakadder-sideload],
which also has photos of each step:

1. Remove the panel from its base.
2. Unscrew the two screws on the back, and carefully pry away the back plate.
3. Unscrew the small screws that hold the board.
4. Remove the tape from the touch panel connector, disconnect it, and lift
   the board.
5. Connect a USB data cable from the computer to the OTG port.

## Changing the partition table

The Android 17 port needs a partition table with two changes:

* The `kernel` and `boot` partitions become one `boot` partition of 64 MiB,
  because a boot image with a recent kernel and Android's ramdisks does not
  fit in 32 MiB.
* `system` is renamed `super`, because Android looks for its partitions under
  that name.

All other partitions keep their place, name and GUID. Only the primary GPT
changes. The stock backup GPT is not valid anyway, and the bootloader and the
kernel only read the primary one.

Put the panel in Rockusb mode and change the partition table:

```sh
adb reboot loader
scripts/flash-usb.sh layout
```

[flash-usb.sh](../scripts/flash-usb.sh) reads the partition table, checks
that it is the stock one, writes the new one made by
[make-gpt.py](../scripts/make-gpt.py), and reads it back. If `adb reboot
loader` does not work, disconnect the USB cable, hold the BOOT button on the
board and reconnect.

The stock firmware no longer starts after this, so write the images right
away.

## Writing the images

```sh
scripts/flash-usb.sh install
```

The script checks the images against `aosp/out/SHA256SUMS`, and then writes
and reads back:

* `boot-v0.img` to `boot`, and `super.img` to `super`: Android.
* `boot-v0-stback.img` to `recovery`, and `super.img` to `stback`: a second
  copy, which the updates over Wi-Fi use (see [updating.md](updating.md)).
* Zeros at the start of `metadata` and `userdata`, so that Android formats
  both at its first boot. It only formats a partition that starts with
  zeros.

Then it reboots the panel. Writing and reading back takes a few minutes.

The `rkdeveloptool` of Debian and Ubuntu is Pine64's fork. Only write raw
images with it. For an Android sparse image, its `write` erases the flash
from the given sector to the end of the eMMC, so the script refuses sparse
images.

## First boot

The first boot takes a few minutes, because Android formats `/metadata` and
`/data` and compiles its apps. There is no setup wizard, so the panel starts
with the list of apps (see [features.md](features.md)). Connect it to Wi-Fi
in Settings, or over USB with adb, which accepts the keys in
`aosp/device-nspanel/adb_keys` (see [aosp.md](aosp.md)):

```sh
adb shell cmd wifi connect-network "<ssid>" wpa2 "<password>"
```

Then adb works over the network as well:

```sh
adb connect <ip address>:5555
```

The panel's IP address should stay the same, for example with a reservation
in the router.

Set the time zone in Settings (System, Date & time). The panel cannot
detect it, and the dark theme schedule uses it for the location (see
[features.md](features.md)). Then install the apps you need with
`adb install`, such as the Home Assistant Companion app, which becomes the
home screen.

The stock firmware has a boot counter in Rockchip's vendor storage, which
the Android 11 port had to reset. That is not needed here, because the
bootloader never counts boots itself, and only the stock system starts the
repair.

## Closing the panel

Reassemble the panel in reverse order. Make sure that the light and
proximity sensor is mounted correctly, as blakadder points out. From now on,
updates go over Wi-Fi.

## Going back to stock

To put the stock firmware back, open the panel again and write the stock
partition table, and the partitions that the installation changed, from the
backup:

```sh
adb reboot loader
scripts/flash-usb.sh stock backup
```

The script checks the backup against its `SHA256SUMS` first. Writing the
userdata partition takes a while, because the whole copy is written,
including the empty space. The copies of `userdata` and `metadata` are
snapshots of the running stock firmware. Android replays their journal when
it mounts them.

[blakadder-sideload]: https://blakadder.com/nspanel-pro-sideload/
