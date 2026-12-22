# SPDX-License-Identifier: Apache-2.0
#
# Sonoff NSPanel Pro 86P as a kiosk wall panel, on plain AOSP: the parts of
# AOSP's handheld products such a panel needs, without telephony, camera and
# the bundled apps.

# 64-bit only: no 32-bit zygote and libraries.
$(call inherit-product, $(SRC_TARGET_DIR)/product/core_64_bit_only.mk)

# System: the framework, WebView, fonts and keyboard layouts, as in
# handheld_system.mk, and of its apps those a panel on Wi-Fi needs. Zygote
# preloads RenderScript classes, which load librs_jni; LocationManagerService
# requires a fused location provider.
$(call inherit-product, $(SRC_TARGET_DIR)/product/media_system.mk)
$(call inherit-product-if-exists, frameworks/base/data/fonts/fonts.mk)
$(call inherit-product-if-exists, external/noto-fonts/fonts.mk)
$(call inherit-product-if-exists, external/roboto-fonts/fonts.mk)
$(call inherit-product-if-exists, external/roboto-flex-fonts/fonts.mk)
$(call inherit-product-if-exists, external/hyphenation-patterns/patterns.mk)
$(call inherit-product-if-exists, frameworks/base/data/keyboards/keyboards.mk)
$(call inherit-product-if-exists, frameworks/webview/chromium/chromium.mk)
# Vector (COLRv1) emoji as in AOSP 15, 4 MB: AOSP 17 defaults to 3D bitmap
# emoji of 216 MB, more than the super partition has room for.
$(call soong_config_set,emoji_fonts,emoji_font_type,COLRv1)
$(call soong_config_set,emoji_fonts,emoji_font_flag_type,2d)
PRODUCT_PACKAGES += \
    CaptivePortalLogin \
    CertInstaller \
    DocumentsUI \
    ExternalStorageProvider \
    framework-audio_effects.xml \
    FusedLocation \
    InputDevices \
    KeyChain \
    librs_jni \
    PacProcessor \
    ProxyHandler \
    UserDictionaryProvider
PRODUCT_SYSTEM_SERVER_APPS += \
    FusedLocation \
    InputDevices \
    KeyChain

# System_ext: system UI, settings (Wi-Fi), the home screen (home/: Home
# Assistant), a launcher (Launcher3, which also draws the navigation bar and
# the recent apps), the screen woken by someone standing in front of the panel
# and off at night (approach/), and a fixed location for sunrise and sunset
# (location/).
$(call inherit-product, $(SRC_TARGET_DIR)/product/media_system_ext.mk)
PRODUCT_PACKAGES += \
    Launcher3QuickStep \
    NSPanelApproach \
    NSPanelHome \
    NSPanelLocation \
    Provision \
    Settings \
    SystemUI

# Compiled in full when built, as they always run: the build has no profiles
# for them, and Android compiles with profiles only when the device idles
# with its screen off, which a wall panel never does.
PRODUCT_DEXPREOPT_SPEED_APPS += \
    Launcher3QuickStep \
    SystemUI

# Installed apps (and their updates) compiled in full too, for the same
# reason, instead of verified only.
PRODUCT_SYSTEM_PROPERTIES += \
    pm.dexopt.install=speed

# No blur behind the notification shade and the recent apps (SystemUI and
# Launcher3 both check this property): SurfaceFlinger blurs on the GPU for
# every frame, and missed about twice as many frames while the shade opened.
# Without blur, the shade is opaque.
PRODUCT_SYSTEM_PROPERTIES += \
    persist.sysui.disableBlur=true

# adb over the network too (port 5555), for a panel in the wall, but only for
# known keys: those in adb_keys, which is not part of the repository (add the
# public keys of your computers, docs/aosp.md), or a key allowed on the
# panel's screen. A userdebug build otherwise lets any client in. The
# connection is authenticated, not encrypted.
PRODUCT_ADB_KEYS := $(wildcard device/sonoff/nspanel/adb_keys)
PRODUCT_SYSTEM_PROPERTIES += \
    ro.adb.secure=1 \
    persist.adb.tcp.port=5555

# Product: the keyboard and the navigation bar modes.
$(call inherit-product, $(SRC_TARGET_DIR)/product/media_product.mk)
PRODUCT_PACKAGES += \
    frameworks-base-overlays \
    LatinIME

# Sounds, from AOSP's current set (AudioPackage14.mk): the alarms and the
# notifications to choose from, one ringtone and the UI effects that
# audio_assets.xml names; without telephony, camera, NFC and a battery the
# rest is never played. A media volume of 10 of 15 for the speaker, as the
# panel has no volume keys (it applies to a new /data).
NSPANEL_SOUNDS := frameworks/base/data/sounds
PRODUCT_COPY_FILES += \
    $(foreach f,Argon Carbon Helium Krypton Neon Oxygen Osmium Platinum Timer,\
        $(NSPANEL_SOUNDS)/alarms/material/ogg/$(f).ogg:$(TARGET_COPY_OUT_PRODUCT)/media/audio/alarms/$(f).ogg) \
    $(foreach f,Ariel Ceres Carme Elara Europa Iapetus Io Rhea Salacia Tethys Titan,\
        $(NSPANEL_SOUNDS)/notifications/material/ogg/$(f).ogg:$(TARGET_COPY_OUT_PRODUCT)/media/audio/notifications/$(f).ogg) \
    $(NSPANEL_SOUNDS)/ringtones/material/ogg/Atria.ogg:$(TARGET_COPY_OUT_PRODUCT)/media/audio/ringtones/Atria.ogg \
    $(foreach f,Effect_Tick KeypressDelete KeypressInvalid KeypressReturn KeypressSpacebar KeypressStandard,\
        $(NSPANEL_SOUNDS)/effects/ogg/$(f).ogg:$(TARGET_COPY_OUT_PRODUCT)/media/audio/ui/$(f).ogg)
PRODUCT_PRODUCT_PROPERTIES += \
    ro.config.alarm_alert=Oxygen.ogg \
    ro.config.media_vol_default=10 \
    ro.config.notification_sound=Tethys.ogg \
    ro.config.ringtone=Atria.ogg

# Apps of mainline modules a wall panel does not use, and no installer for
# dynamic system updates (GSIs).
PRODUCT_COPY_FILES += \
    device/sonoff/nspanel/sysconfig/nspanel-packages.xml:$(TARGET_COPY_OUT_PRODUCT)/etc/sysconfig/nspanel-packages.xml
PRODUCT_NO_DYNAMIC_SYSTEM_UPDATE := true

$(call inherit-product, $(SRC_TARGET_DIR)/product/media_vendor.mk)
$(call inherit-product, $(SRC_TARGET_DIR)/product/updatable_apex.mk)
$(call inherit-product, $(SRC_TARGET_DIR)/product/generic_ramdisk.mk)
$(call inherit-product, $(SRC_TARGET_DIR)/product/languages_full.mk)
$(call inherit-product, frameworks/native/build/phone-xhdpi-2048-dalvik-heap.mk)

$(call inherit-product, device/sonoff/nspanel/device.mk)

# APEXes uncompressed in super (which EROFS compresses): compressed ones are
# unpacked into /data on every boot, 260 MB of the 384 MB cache partition.
# Here, as updatable_apex.mk's value would win over device.mk's.
PRODUCT_COMPRESSED_APEX := false

PRODUCT_NAME := nspanel
PRODUCT_DEVICE := nspanel
PRODUCT_BRAND := Sonoff
PRODUCT_MODEL := NSPanel Pro 86P
PRODUCT_MANUFACTURER := ITEAD
PRODUCT_CHARACTERISTICS := tablet,nosdcard
