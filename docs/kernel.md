# Kernel

  * [Building](#building)
  * [Device tree](#device-tree)
  * [Configuration](#configuration)
  * [Patches](#patches)

The panel runs the [Android common kernel][ack] `android17-6.18`, the kernel
that Android 17 is made for, with the board support of [WallView][wallview]
and this project's own patches. Everything is built in, so the kernel loads
no modules.

The stock bootloader, Rockchip's U-Boot 2017.09, starts it from an Android
boot image of version 0, with the device tree in a Rockchip resource image.
`aosp/repack-boot-v0.sh` packs that boot image from the output of this build
and the ramdisks of the Android build (see [aosp.md](aosp.md)).

## Building

The build runs in a container, with Clang 21 and Rust 1.91.1, the versions
the kernel asks for. From the root of the repository:

```sh
podman build -t nspanel-ack kernel
podman run --rm -v "$PWD":/work -w /work/kernel nspanel-ack ./build.sh
```

[kernel/build.sh](../kernel/build.sh) fetches what it needs into
`kernel/src`, at pinned revisions, and checks each download with its SHA-256
checksum:

* The kernel, at the revision that the patches are made for.
* WallView's patches and device tree, from its repository.
* The Wi-Fi firmware, from linux-firmware.
* `resource_tool`, which packs the device tree for the bootloader, from
  Rockchip's kernel.

The Bluetooth firmware of the RTL8723DS is not in linux-firmware, so the
script takes it from the stock vendor partition in the backup of your own
panel (see [installing.md](installing.md)). It looks for the backup in
`backup/` in the repository. If yours is elsewhere, mount it and point
`BACKUP` to it:

```sh
podman run --rm -v "$PWD":/work -v /path/to/backup:/backup:ro \
    -e BACKUP=/backup -w /work/kernel nspanel-ack ./build.sh
```

The output is in `kernel/out`: the kernel (`Image`), the device tree
(`rk-kernel-aosp.dtb`), its configuration and `resource_tool`. The first
build, with the downloads, takes about 5 minutes on 20 threads, and the
sources take 2 GiB; later builds only compile what changed. Set `JOBS` to use
fewer threads.

## Device tree

The device tree of the board is WallView's, for the mainline kernel.
[px30-nspanel-pro-86p-aosp.dts](../kernel/px30-nspanel-pro-86p-aosp.dts)
adds what Android needs, and works around the stock bootloader:

* The kernel command line, which the bootloader extends with the boot
  image's own. The serial console only shows errors, because it prints with
  interrupts off, and a burst of messages once starved the GPU's interrupt
  until the panel froze. A stuck task, a lockup or an RCU stall makes the
  kernel panic, and a panic restarts the panel after 10 seconds. The
  hardware watchdog, which the kernel feeds, covers a freeze of the whole
  chip. ramoops keeps the kernel log of the previous boot in
  `/sys/fs/pstore`.
* The memory runs at 666 MHz, which WallView's patch sets through the
  bootloader's trust firmware.
* The bootloader applies the clocks that the device tree assigns.
  Mainline's assignments set the peripheral bus clocks wrong, and the kernel
  then hangs bringing up the eMMC, so this device tree only assigns the
  clocks that the stock one does.
* The CPU runs up to 1512 MHz, as with the stock kernel. The GPU stops at
  400 MHz: at 480 MHz the whole chip froze under load, because the GPU
  shares its supply with the memory controller.
* A reboot mode `recovery-once`, which starts the recovery partition once,
  for testing a new kernel or Android (see [updating.md](updating.md)).
* The codec records what the speaker plays, as the reference for echo
  cancellation, and sends it along with the two microphones, as in the stock
  device tree.
* The HEVC decoder, which the PX30's device tree lacks.

The bootloader reads the device tree from the image it boots, before it
starts the kernel. A device tree it cannot handle hangs the bootloader
itself, and WallView lost a panel that way. Always test a new device tree
from the recovery partition first: a power cycle then returns to the boot
partition.

## Configuration

[nspanel-pro-86p.config](../kernel/nspanel-pro-86p.config) is a fragment for
the kernel's `gki_defconfig`. The build checks that every option in it
sticks. Its comments explain each choice; the main ones are:

* All drivers of the board built in: display, GPU, touch, eMMC, Wi-Fi,
  Bluetooth, sound, the light and proximity sensor, the video decoders and
  the watchdog.
* The Wi-Fi and Bluetooth firmware built in, because the drivers probe
  before Android can serve firmware.
* Bluetooth through the kernel (`hci_uart`, 3-wire UART), which AOSP's
  default Bluetooth HAL uses over an HCI user channel.
* BPF type information (BTF), without which Android's BPF loader stops the
  boot.
* Compressed swap in RAM (zram, LZ4).
* Much of what GKI builds in for other devices left out, to keep the boot
  image within the 64 MiB of the boot partition.

## Patches

The build applies WallView's patches first, then this project's.

WallView's, fetched from its repository:

* A driver for the display panel, with a 90 Hz mode, and support for the
  CST226SE touch controller.
* A fix for the RTL8723DS in the Bluetooth driver.
* Setting the memory clock at boot.
* Fixes for the thermal sensor, which gets stuck.
* Starting the watchdog at boot.
* A microphone gain control for the RK817 codec.
* Keeping the PMIC on during a warm reboot.

This project's, in [kernel/patches](../kernel/patches):

* 0001: Reports SELinux policy version 32. Made for Android 11, whose `secilc`
  accepts no newer versions; AOSP 17 works with it as well.
* 0002: Accepts a reboot mode followed by a reason (`bootloader,<reason>`), as
  Android's `init` reboots after a fatal error.
* 0003: Drops two Rust flags that only Android's patched `rustc` knows.
* 0004: Adds the GEM ioctls of the vendor kernel to the Rockchip DRM driver,
  which the Rockchip backend of minigbm uses to allocate buffers.
* 0005: Restores the registers of the PDM interface after its reset, so that
  the microphones keep their configuration.
* 0006: Lets the RK817 codec send its recording of the speaker over PDM, as the
  reference of the echo canceller.
* 0007: Fixes cached (non-coherent) buffers in videobuf2:
  `dma_alloc_noncontiguous()` fails with other attributes than single pages.
* 0008: Allows cached decoded pictures in the Hantro (VPU) driver. The CPU
  copies every picture, and with caching 1080p H.264 decodes in real time.
* 0009 to 0013: The HEVC backend of the rkvdec driver and the variant support
  it needs, from mainline (3595375c2301, 603bf462adff, b26d95f9c654,
  3dcfa3d12785 and 664b42898db7), by Jonas Karlman and Alex Bee.
* 0014: The PX30's VPU and HEVC decoder share one port to memory, which a bit
  in the GRF gives to one of them. This adds a helper that both drivers use
  for each job, to switch the port and to program their IOMMU.
* 0015: Adds the PX30's HEVC decoder to rkvdec: 8-bit HEVC up to 1920 pixels
  wide.
* 0016: Makes the Hantro driver of the PX30 switch the shared memory port.
* 0017: Lets an IOMMU leave its enabling to its master
  (`rockchip,disable-device-link-resume`), for the decoders that share the
  memory port.
* 0018: Allows cached decoded pictures in the rkvdec driver, as 0008 does for
  Hantro.
* 0019: Handles a receive timeout without data in DMA mode in the DesignWare
  UART driver. Bringing up the Bluetooth controller sometimes caused an endless
  interrupt, which froze the panel during boot.

[ack]: https://android.googlesource.com/kernel/common/+/refs/heads/android17-6.18
[wallview]: https://github.com/bzumik1/wallview
