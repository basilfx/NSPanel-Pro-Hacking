# Features

  * [Light sensor](#light-sensor)
  * [Proximity sensor](#proximity-sensor)
  * [Waking up on approach](#waking-up-on-approach)
  * [Night mode](#night-mode)
  * [Dark theme](#dark-theme)
  * [Home screen](#home-screen)
  * [WebView](#webview)
  * [Measuring](#measuring)

These features make the panel work as a wall panel: the light and proximity
sensor, a screen that turns on when someone walks up and off at night, the
dark theme from sunset to sunrise, and Home Assistant as the home screen.
Their code is in the device tree (see [aosp.md](aosp.md)).

## Light sensor

The panel has a Sensortek STK33xx light and proximity sensor behind the top
edge of the front glass, which the kernel's `stk3310` driver handles. The
sensors HAL ([sensors](../aosp/device-nspanel/sensors)) is AOSP's example
HAL, and reads both from sysfs.

The chip keeps its gain and integration time until it loses power, and the
driver does not set them. After the stock firmware, they are what the stock
kernel set. After a power cut, they are the chip's defaults, which are far
less sensitive: the light sensor then counts in steps of 6.4 lux. So when
the HAL starts, it sets the stock kernel's values for both sensors: gain 3
and an integration time of 0.74 ms.

The front glass makes the readings low. The light sensor reports the raw
count times 0.1 as lux:

| Condition                                   | Raw count  |
|---------------------------------------------|------------|
| Dark room at night, also with the screen on | 0          |
| Room light on at night                      | about 750  |
| A lamp at night, on a desk                  | about 15   |
| Daylight indoors, on a desk by a window     | 140 to 310 |

The screen's own light does not reach the sensor. Adaptive brightness is on
by default, with a curve in the [framework's overlay][overlay]:

| Light (lux) | Value | Backlight |
|-------------|-------|-----------|
| 0           | 9     | about 33% |
| 1           | 15    | about 42% |
| 3           | 35    | about 61% |
| 10          | 70    | about 76% |
| 30          | 120   | about 87% |
| 100         | 180   | about 95% |
| 300         | 255   | 100%      |

The values are in linear light, from 0 to 255, and drm_hwcomposer converts
them to the backlight's perceptual levels with the HLG curve. The display's
minimum is 9. Android interpolates between the points.

To tune the curve for your room, keep adaptive brightness on, and set the
brightness slider to what looks right in each condition. Android shifts its
curve to match, and shows the measured light and the brightness it chose:

```sh
adb shell dumpsys display | grep BrightnessEvent
```

An app that sets the brightness itself overrides adaptive brightness.

## Proximity sensor

The proximity sensor measures how much infrared light from its own LED comes
back. Readings with the panel in the wall:

| What                              | Raw count                    |
|-----------------------------------|------------------------------|
| Nothing in front, dark            | 54 to 59                     |
| Nothing in front, room light on   | 58 to 63                     |
| Nothing in front, daylight        | 71 to 72                     |
| A hand at about 5 cm              | 1200 to 3800                 |
| A hand at about 10 cm             | 410 to 520                   |
| A hand at about 20 cm             | 78 to 86                     |
| A hand at about 40 cm             | 57 to 61, as nothing         |
| Someone walking up, standing      | 87 to 320, mostly 100 to 200 |
| Someone walking past at a metre   | as nothing                   |

With nothing in front, the reading is the background: the LED's light that
the front glass reflects, plus infrared from the light in the room. It is
steady, but daylight raises it.

The HAL reports near or far:

* Near at the background plus 30, and far again at the background plus 12.
  That catches someone standing in front of the panel, or a hand within
  about 20 cm, but not someone walking past.
* The background is the lowest reading since the sensor was enabled,
  starting from 56. It rises by 1 for every 5 seconds that the reading stays
  above it, whether near or far, so it follows daylight and dust on the
  glass. A reading that lasts therefore ends up far, even someone standing
  in front of the panel: at a reading of 150, after about 7 minutes.

The thresholds above are those of the normal sensitivity. A low sensitivity
is near at the background plus 60 and far at plus 25, so someone has to come
closer. A high one is near at plus 18 and far at plus 8, so it reacts to
someone further away, and still stays clear of the background's noise of a
few counts. The approach app sets the sensitivity (see
[Waking up on approach](#waking-up-on-approach)), and the HAL reads it from
the property `nspanel.proximity.sensitivity`.

The HAL does not copy the stock kernel's driver, which set its thresholds
only after something came within about 10 cm, and reported nothing until
then.

## Waking up on approach

[approach](../aosp/device-nspanel/approach) is a system app that Android
keeps running. While the proximity sensor reports near, the app reports
user activity every 10 seconds. That brightens the dimmed screen, or turns
it on at night, and keeps it on while someone stands in front of the panel.
The sensor sees someone within about 30 to 50 cm. If you read the panel from
further away, you may need a longer screen timeout (Settings, Display).

The app's settings are in Settings, Display, Screen on approach: whether
walking up to the panel turns the screen on, the sensitivity of the
proximity sensor (low, normal or high), and whether the screen turns off at
night. They are global settings, so adb can set them too:

```sh
adb shell settings put global nspanel_approach 0
adb shell settings put global nspanel_proximity_sensitivity high
adb shell settings put global nspanel_night_mode 0
```

## Night mode

By day, "stay awake while charging" is on, so the screen dims after its
timeout instead of turning off. At night, the same app switches "stay
awake" off, so the screen turns off after its timeout. It is night while a
mode that silences notifications is on (Settings, Modes). Do Not Disturb is
such a mode, but you can only switch it on by hand. For a schedule, use a
mode such as "Sleeping", for example from 00:00 to 07:00. By default, a
scheduled mode also ends when an alarm goes off, and the night ends with it.

At night, walking up to the panel or touching it turns the screen on, and it
turns off again a minute after the last activity. A touch on a screen that is
off only turns it on ([input](../aosp/device-nspanel/input)). When the mode
ends, the screen turns on, and goes back to dimming after its timeout.

With "Off at night" switched off (Settings, Display, Screen on approach), the
screen dims at night as well, as by day.

## Dark theme

The dark theme can follow sunset and sunrise (Settings, Display, Dark
theme), which needs a location. The panel has no GPS, and AOSP has no
network location service. Instead, [location](../aosp/device-nspanel/location)
acts as Android's network location provider, and reports a fixed location.
By default, that is the main city of the time zone, from IANA's `zone.tab`.
The panel cannot detect its time zone, so set it in Settings (System, Date &
time). For a more precise location:

```sh
adb shell settings put global nspanel_location <latitude>,<longitude>
```

Settings only offers the schedule once Android has a last known location, so
at boot the provider also sets its location as the last known one. That
needs background location access, which the provider gets as a default
permission on a new `/data`. On a `/data` from a build without that default
permission, grant it once:

```sh
for p in COARSE FINE BACKGROUND; do
    adb shell pm grant android.nspanel.location \
        android.permission.ACCESS_${p}_LOCATION
done
```

Android normally switches an automatic dark theme only when the screen turns
off, so that the theme does not change while someone looks at it. The
panel's screen does not turn off by day, so a framework patch makes it
switch at once.

## Home screen

[home](../aosp/device-nspanel/home) is the home screen. Pressing Home opens
the Home Assistant Companion app. Pressing Home while that app is in front
shows a plain list of the apps, and Home from the list or from another app
returns to Home Assistant. If Home Assistant is not installed, Home always
shows the list.

It prefers the minimal build of the Home Assistant app, without Google
services, and falls back to the full one. To open another app instead:

```sh
adb shell settings put global nspanel_home_app <package>
```

This does not save memory: Launcher3 stays installed, because it draws the
navigation bar and the recent apps.

## WebView

Home Assistant's dashboard runs in Android's WebView. AOSP's
(`com.android.webview`) is part of the system image, signed with AOSP's test
key, so no published APK updates it. Google's (`com.google.android.webview`)
can be installed next to it. An [overlay][webview-overlay] adds it to the
packages that Android accepts as its WebView.

Install the APK of Android System WebView for arm64, and choose it in the
developer options (WebView implementation), or with adb:

```sh
adb install <webview.apk>
adb shell cmd webviewupdate set-webview-implementation \
    com.google.android.webview
```

A newer version only has to be installed. When Google's WebView is removed,
Android uses AOSP's again.

## Measuring

[proxlog.sh](../aosp/tools/sensors/proxlog.sh) prints the raw proximity and
light counts about every 0.4 seconds. It only reads them from sysfs:

```sh
aosp/tools/sensors/proxlog.sh 100
```

[Sens.java](../aosp/tools/sensors/Sens.java) prints the events of the light
and proximity sensor as Android reports them through the framework's
`SensorManager`. Run it from the `aosp` folder after a build of the tree:

```sh
T=aosptree17
mkdir -p /tmp/sens
$T/prebuilts/jdk/jdk21/linux-x86/bin/javac --release 17 \
    -cp $T/prebuilts/sdk/current/public/android.jar -d /tmp/sens \
    tools/sensors/Sens.java
$T/prebuilts/jdk/jdk21/linux-x86/bin/java -cp $T/prebuilts/r8/r8.jar \
    com.android.tools.r8.D8 --min-api 34 --output /tmp/sens \
    --lib $T/prebuilts/sdk/current/public/android.jar /tmp/sens/*.class
adb push /tmp/sens/classes.dex /data/local/tmp/sens.dex
adb shell CLASSPATH=/data/local/tmp/sens.dex app_process /system/bin Sens 20
```

`adb shell dumpsys sensorservice` lists the sensors, their clients and their
recent events.

[overlay]: ../aosp/device-nspanel/overlays/frameworks_res/res/values/config.xml
[webview-overlay]: ../aosp/device-nspanel/overlays/frameworks_res/res/xml/config_webview_packages.xml
