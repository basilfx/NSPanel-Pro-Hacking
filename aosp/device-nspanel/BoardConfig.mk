# SPDX-License-Identifier: Apache-2.0
#
# Sonoff NSPanel Pro 86P: Rockchip PX30 (4x Cortex-A35, Mali-G31), 2 GB,
# 480x480 MIPI DSI panel, RTL8723DS Wi-Fi/Bluetooth.

DEVICE_PATH := device/sonoff/nspanel

include build/make/target/board/BoardConfigMainlineCommon.mk

# 64-bit only. AOSP has no Cortex-A35 tuning; the A53 is its closest.
TARGET_ARCH := arm64
TARGET_ARCH_VARIANT := armv8-a
TARGET_CPU_ABI := arm64-v8a
TARGET_CPU_VARIANT := cortex-a53
TARGET_BOARD_PLATFORM := px30
TARGET_BOOTLOADER_BOARD_NAME := nspanel
TARGET_NO_BOOTLOADER := true

# The panel starts the vendor boot chain, whose U-Boot passes an empty
# androidboot.slot_suffix and boots boot images v0 only: no A/B, and
# repack-boot-v0.sh packs the kernel (the Android common kernel
# android17-6.18, built outside AOSP by kernel/build.sh), the vendor ramdisk
# and the generic ramdisk into a v0 image. AOSP itself builds no kernel and
# no boot image. The image goes into the boot partition (64 MiB: the stock
# kernel and boot partitions merged), and one that boots Android from stback,
# or a boot image under test, into recovery, which `adb reboot recovery-once`
# starts once (the kernel's device tree maps that reason to U-Boot's recovery
# mode).
TARGET_NO_KERNEL := true
TARGET_NO_RECOVERY := true
AB_OTA_UPDATER := false
BOARD_USES_GENERIC_KERNEL_IMAGE := true
BOARD_MOVE_RECOVERY_RESOURCES_TO_VENDOR_BOOT := true
BOARD_BOOT_HEADER_VERSION := 4
BOARD_INIT_BOOT_HEADER_VERSION := 4
BOARD_MKBOOTIMG_ARGS += --header_version $(BOARD_BOOT_HEADER_VERSION)
BOARD_MKBOOTIMG_INIT_ARGS += --header_version $(BOARD_INIT_BOOT_HEADER_VERSION)
BOARD_KERNEL_PAGESIZE := 4096
BOARD_KERNEL_CMDLINE := androidboot.hardware=nspanel console=ttyS2,1500000n8 earlycon=uart8250,mmio32,0xff160000
BOARD_RAMDISK_USE_LZ4 := true
BOARD_VENDOR_BOOTIMAGE_PARTITION_SIZE := 33554432
BOARD_INIT_BOOT_IMAGE_PARTITION_SIZE := 8388608

# No verified boot: the vendor U-Boot does not check it.
BOARD_AVB_ENABLE := false

# Dynamic partitions in a super image of 1 GiB, which boots from either of
# two partitions: super, the stock system partition renamed (1.5 GiB), and
# stback (1 GiB), for a trial of a new Android before it replaces super
# (androidboot.super_partition=stback, repack-boot-v0.sh). EROFS, to keep them
# small.
BOARD_FLASH_BLOCK_SIZE := 512
BOARD_SUPER_PARTITION_SIZE := 1073741824
BOARD_SUPER_PARTITION_GROUPS := nspanel_dynamic_partitions
BOARD_NSPANEL_DYNAMIC_PARTITIONS_SIZE := 1063256064
BOARD_NSPANEL_DYNAMIC_PARTITIONS_PARTITION_LIST := system system_ext product vendor
BOARD_BUILD_SUPER_IMAGE_BY_DEFAULT := true
# Raw images: super.img is written as it is (rkdeveloptool).
TARGET_USERIMAGES_SPARSE_EXT_DISABLED := true
TARGET_USERIMAGES_SPARSE_EROFS_DISABLED := true
# No A/B, so no second system partition for preopted code.
BOARD_USES_SYSTEM_OTHER_ODEX :=
BOARD_USES_VENDORIMAGE := true
BOARD_USES_PRODUCTIMAGE := true
BOARD_SYSTEMIMAGE_FILE_SYSTEM_TYPE := erofs
BOARD_SYSTEM_EXTIMAGE_FILE_SYSTEM_TYPE := erofs
BOARD_PRODUCTIMAGE_FILE_SYSTEM_TYPE := erofs
BOARD_VENDORIMAGE_FILE_SYSTEM_TYPE := erofs

BOARD_VENDOR_SEPOLICY_DIRS += $(DEVICE_PATH)/sepolicy/vendor
# A property of the system that the vendor's sensors HAL reads (the proximity
# sensor's sensitivity), so its type is in system_ext's public policy.
SYSTEM_EXT_PUBLIC_SEPOLICY_DIRS += $(DEVICE_PATH)/sepolicy/system_ext/public
SYSTEM_EXT_PRIVATE_SEPOLICY_DIRS += $(DEVICE_PATH)/sepolicy/system_ext/private
DEVICE_MANIFEST_FILE := $(DEVICE_PATH)/vintf/manifest.xml
DEVICE_MATRIX_FILE := $(DEVICE_PATH)/vintf/compatibility_matrix.xml

# Wi-Fi: wpa_supplicant over nl80211.
WPA_SUPPLICANT_VERSION := VER_0_8_X
BOARD_WPA_SUPPLICANT_DRIVER := NL80211
WIFI_HIDL_UNIFIED_SUPPLICANT_SERVICE_RC_ENTRY := true

# Mesa, upstream 26.3.2, built with Meson by its own android/Android.mk,
# optimized and without assertions. Its host tools come from
# build-mesa-host.sh (run by build.sh), so the Android build of Mesa needs no
# LLVM.
BOARD_MESA3D_USES_MESON_BUILD := true
BOARD_MESA3D_GALLIUM_DRIVERS := panfrost
BOARD_MESA3D_VULKAN_DRIVERS :=
BOARD_MESA3D_MESON_ARGS := \
    -Db_ndebug=true \
    -Dmesa-clc=system -Dprecomp-compiler=system \
    --native-file=$(abspath $(OUT_DIR)/mesa-host/native.ini)
