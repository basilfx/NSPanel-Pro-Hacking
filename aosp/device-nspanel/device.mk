# SPDX-License-Identifier: Apache-2.0
#
# Sonoff NSPanel Pro 86P (Rockchip PX30): the vendor part.

DEVICE_PATH := device/sonoff/nspanel

PRODUCT_SHIPPING_API_LEVEL := 34
PRODUCT_USE_DYNAMIC_PARTITIONS := true
PRODUCT_BUILD_SUPER_PARTITION := true
PRODUCT_AAPT_CONFIG := normal mdpi
PRODUCT_AAPT_PREF_CONFIG := mdpi

# Boot: init scripts, the fstab (also for first stage init in the vendor
# ramdisk) and device node permissions.
PRODUCT_COPY_FILES += \
    $(DEVICE_PATH)/fstab.nspanel:$(TARGET_COPY_OUT_VENDOR)/etc/fstab.nspanel \
    $(DEVICE_PATH)/fstab.nspanel:$(TARGET_COPY_OUT_VENDOR_RAMDISK)/first_stage_ramdisk/fstab.nspanel \
    $(DEVICE_PATH)/init/init.nspanel.rc:$(TARGET_COPY_OUT_VENDOR)/etc/init/hw/init.nspanel.rc \
    $(DEVICE_PATH)/init/init.nspanel.usb.rc:$(TARGET_COPY_OUT_VENDOR)/etc/init/init.nspanel.usb.rc \
    $(DEVICE_PATH)/init/logcat_kmsg.sh:$(TARGET_COPY_OUT_VENDOR)/bin/logcat_kmsg.sh \
    $(DEVICE_PATH)/ueventd.rc:$(TARGET_COPY_OUT_VENDOR)/etc/ueventd.rc

# The touchscreen: a touch turns on the screen when it is off (input/).
PRODUCT_COPY_FILES += \
    $(DEVICE_PATH)/input/Hynitron_cst3xx_Touchscreen.idc:$(TARGET_COPY_OUT_VENDOR)/usr/idc/Hynitron_cst3xx_Touchscreen.idc

# Feature declarations: a touch screen without telephony or camera, with a
# light and a proximity sensor.
PRODUCT_COPY_FILES += \
    $(DEVICE_PATH)/permissions/nspanel_core_hardware.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/nspanel_core_hardware.xml \
    frameworks/native/data/etc/android.hardware.sensor.light.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.sensor.light.xml \
    frameworks/native/data/etc/android.hardware.sensor.proximity.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.sensor.proximity.xml \
    frameworks/native/data/etc/android.hardware.wifi.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.wifi.xml \
    frameworks/native/data/etc/android.hardware.bluetooth.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.bluetooth.xml \
    frameworks/native/data/etc/android.hardware.bluetooth_le.xml:$(TARGET_COPY_OUT_VENDOR)/etc/permissions/android.hardware.bluetooth_le.xml

# Graphics: Mesa (Panfrost) for OpenGL ES 3.1, minigbm (its Rockchip backend)
# for buffers and drm_hwcomposer (HWC3) for the display.
PRODUCT_PACKAGES += \
    android.hardware.composer.hwc3-service.drm \
    android.hardware.graphics.allocator-service.minigbm \
    libEGL_mesa \
    libGLESv1_CM_mesa \
    libGLESv2_mesa \
    libgallium_dri \
    mapper.minigbm
PRODUCT_VENDOR_PROPERTIES += \
    ro.hardware.egl=mesa \
    ro.opengles.version=196609 \
    ro.sf.lcd_density=160

# Display refresh rate, navigation bar, settings defaults; no battery in
# SystemUI and Settings.
PRODUCT_PACKAGES += \
    nspanel_frameworks_res_overlay \
    nspanel_settings_overlay \
    nspanel_settings_provider_overlay \
    nspanel_systemui_overlay

# Security: software KeyMint and Gatekeeper, the ones the GloDroid build used
# (keys in /data stay valid). AOSP's AIDL nonsecure Gatekeeper APEX is made
# for Cuttlefish's SELinux policy and does not start here.
PRODUCT_PACKAGES += \
    android.hardware.gatekeeper@1.0-service.software \
    android.hardware.security.keymint-service

# Health: mains power and no battery (health/).
PRODUCT_PACKAGES += \
    android.hardware.health-service.nspanel

# Power: AOSP's example HAL with a CPU and GPU boost while touched (power/).
PRODUCT_PACKAGES += \
    android.hardware.power-service.nspanel

# Sensors: AOSP's example HAL with the light and proximity sensor, a
# Sensortek STK33xx (sensors/).
PRODUCT_PACKAGES += \
    android.hardware.sensors-service.nspanel

# Video decoding on the video decoders (a Hantro G1, and rkvdec for HEVC): a
# Codec2 service with FFmpeg and the V4L2 Request API (media/, vendor/ffmpeg),
# for H.264, MPEG-2 and VP8 up to 1920 x 1088 and HEVC up to 1920 wide, before
# AOSP's software codecs.
PRODUCT_PACKAGES += \
    android.hardware.media.c2-service.nspanel
PRODUCT_COPY_FILES += \
    $(DEVICE_PATH)/media/media_codecs.xml:$(TARGET_COPY_OUT_VENDOR)/etc/media_codecs.xml
# The framework's Codec2 stores through AIDL, as Cuttlefish's, not HIDL (its
# default): the service is AIDL only, the only Codec2 HAL that AOSP 17's
# compatibility matrix has for vendor codecs.
PRODUCT_VENDOR_PROPERTIES += \
    media.c2.hal.selection=aidl

# Audio: AOSP's example HAL, whose primary module plays to ALSA card 0, the
# RK817 codec, configured as Cuttlefish does it; nspanel-audio sets the
# codec up for the speaker at boot. The microphones are on the PDM card, 1,
# whose capture of four channels also has the codec's ADC on the speaker
# (the device tree): the HAL records the microphones from channels 2 and 3,
# cancels the echo of channel 1 and suppresses noise (patches of the HAL,
# patches-aosp); stronger suppression tends to hurt speech recognition. The
# tinyalsa tools for debugging.
PRODUCT_PACKAGES += \
    com.android.hardware.audio \
    nspanel-audio
PRODUCT_VENDOR_PROPERTIES += \
    ro.vendor.audio.primary.mic=CARD_1_DEV_0 \
    ro.vendor.audio.primary.mic.channels=4 \
    ro.vendor.audio.primary.mic.inputs=2,3 \
    ro.vendor.audio.primary.mic.noise_suppression=moderate \
    ro.vendor.audio.primary.mic.reference=1
PRODUCT_PACKAGES_DEBUG += \
    tinycap2 \
    tinymix2 \
    tinypcminfo2 \
    tinyplay2
PRODUCT_COPY_FILES += \
    $(DEVICE_PATH)/audio/audio_policy_configuration.xml:$(TARGET_COPY_OUT_VENDOR)/etc/audio_policy_configuration.xml \
    $(DEVICE_PATH)/audio/primary_audio_policy_configuration.xml:$(TARGET_COPY_OUT_VENDOR)/etc/primary_audio_policy_configuration.xml \
    frameworks/av/services/audiopolicy/config/r_submix_audio_policy_configuration.xml:$(TARGET_COPY_OUT_VENDOR)/etc/r_submix_audio_policy_configuration.xml \
    frameworks/av/services/audiopolicy/config/bluetooth_audio_policy_configuration_7_0.xml:$(TARGET_COPY_OUT_VENDOR)/etc/bluetooth_audio_policy_configuration_7_0.xml \
    frameworks/av/services/audiopolicy/config/usb_audio_policy_configuration.xml:$(TARGET_COPY_OUT_VENDOR)/etc/usb_audio_policy_configuration.xml \
    frameworks/av/services/audiopolicy/config/stub_audio_policy_configuration.xml:$(TARGET_COPY_OUT_VENDOR)/etc/stub_audio_policy_configuration.xml \
    frameworks/av/services/audiopolicy/config/audio_policy_volumes.xml:$(TARGET_COPY_OUT_VENDOR)/etc/audio_policy_volumes.xml \
    frameworks/av/services/audiopolicy/config/default_volume_tables.xml:$(TARGET_COPY_OUT_VENDOR)/etc/default_volume_tables.xml \
    hardware/interfaces/audio/aidl/default/audio_effects_config.xml:$(TARGET_COPY_OUT_VENDOR)/etc/audio_effects_config.xml

# Bluetooth: the RTL8723DS through the kernel (hci0) and an HCI user channel.
PRODUCT_PACKAGES += \
    android.hardware.bluetooth-service.default

# Wi-Fi: wpa_supplicant over nl80211 (rtw88), without a vendor Wi-Fi HAL.
PRODUCT_PACKAGES += \
    libwpa_client \
    wificond \
    wpa_supplicant
PRODUCT_COPY_FILES += \
    $(DEVICE_PATH)/wifi/wpa_supplicant.conf:$(TARGET_COPY_OUT_VENDOR)/etc/wifi/wpa_supplicant.conf \
    $(DEVICE_PATH)/wifi/wpa_supplicant_overlay.conf:$(TARGET_COPY_OUT_VENDOR)/etc/wifi/wpa_supplicant_overlay.conf \
    $(DEVICE_PATH)/wifi/p2p_supplicant_overlay.conf:$(TARGET_COPY_OUT_VENDOR)/etc/wifi/p2p_supplicant_overlay.conf
PRODUCT_VENDOR_PROPERTIES += \
    wifi.interface=wlan0

# The frp partition holds the factory reset protection of the stock firmware:
# keep PersistentDataBlockService off it.
PRODUCT_VENDOR_PROPERTIES += \
    ro.frp.pst=
