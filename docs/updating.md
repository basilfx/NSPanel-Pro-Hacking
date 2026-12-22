# Updating

  * [How it works](#how-it-works)
  * [Updating Android](#updating-android)
  * [Updating the kernel](#updating-the-kernel)
  * [When something goes wrong](#when-something-goes-wrong)

Once installed, the panel is updated over Wi-Fi with adb, so it can stay in
the wall. Every new version boots once as a trial first, and the panel
returns to the old version if the trial fails.

## How it works

The installation keeps two copies of Android. The panel normally runs the
one in `super`, and the `recovery` partition (`boot-v0-stback.img`) boots
the one in `stback`. After `adb reboot recovery-once`, the bootloader starts
`recovery` for one boot only, and any reboot after that starts `boot` again.

[remote-update.sh](../scripts/remote-update.sh) writes a new version to
`stback`, boots it once from `recovery`, and only copies it to `super` when
you confirm that it works. A trial that fails returns to the old version in
`super`:

* A kernel panic restarts the panel after 10 seconds, and the hardware
  watchdog covers a freeze of the whole chip.
* A fatal error of Android's `init` restarts the panel normally.
* Unless you confirm the trial within 15 minutes of its boot, the watchdog
  resets the panel. This also covers a trial that comes up without Wi-Fi.

The script only writes to partitions that the running Android does not use.
It checks every image against `aosp/out/SHA256SUMS`, also on the panel,
before and after writing it. It copies each image to `/data/local/tmp`
first, which takes about 10 minutes for `super.img` over Wi-Fi. If a step is
interrupted, run it again, and it reuses a complete copy that is already on
the panel.

The script needs adb over the network, with a key that the build accepts
(see [aosp.md](aosp.md)), and root, which a `userdebug` build gives through
`su`. Set `PANEL` to the panel's address:

```sh
export PANEL=192.168.1.20:5555
```

## Updating Android

After building Android and packing the boot images (see [aosp.md](aosp.md)):

```sh
scripts/remote-update.sh stage
scripts/remote-update.sh trial
```

`stage` writes `super.img` to `stback` and `boot-v0-stback.img` to
`recovery`. `trial` checks both and reboots once into the new version. Check
that it works, then run:

```sh
scripts/remote-update.sh promote
```

`promote` confirms the trial, copies `stback` to `super` on the panel, and
reboots into it.

Every build also changes the boot images, because the ramdisks carry the
build's details, so update `boot` next, as described below. Each step that
reboots takes a minute or two, and the whole update about 20 minutes.

To keep a trial longer than 15 minutes, confirm it first:

```sh
scripts/remote-update.sh confirm
```

## Updating the kernel

A new boot image (a new kernel, device tree or command line) first boots
once from `recovery`, and the script only writes it to `boot` from that test
boot:

```sh
scripts/remote-update.sh test
scripts/remote-update.sh boot
```

`test` writes `boot-v0.img` to `recovery` and reboots once into it. `boot`
checks that the panel runs that image's kernel and command line, writes it to
`boot`, and puts `boot-v0-stback.img` back in `recovery`. If the test boot
does not come up, a power cycle starts the old kernel in `boot` again.

`status` shows where Android runs from, and which image each partition holds:

```sh
scripts/remote-update.sh status
```

## When something goes wrong

If writing `super` is interrupted, for example by a power cut, the copy in
`stback` is still whole. After a fatal error of `init`, the boot image in
`boot` starts `recovery` once, which boots that copy, so you can run
`promote` again.

If a kernel or device tree that does not boot ends up in `boot` without a
test, you need the bootloader's serial console, or you have to open the
panel and write the images over USB again (see
[installing.md](installing.md)):

```sh
scripts/flash-usb.sh update
```

Both copies of Android use the same `/data`. A trial of a new Android
release can convert data that the old version then cannot read. Between
builds of the same release that does not happen.

`super.img` must fit in `stback`, which holds 1 GiB. The build refuses a
larger image.
