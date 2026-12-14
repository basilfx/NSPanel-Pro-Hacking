#!/system/bin/sh

# The panel has no battery or charger (/sys/class/power_supply is empty), so
# Android 11 sees an "unknown" battery state. SystemUI then crash-loops in
# BatteryMeterView, and "Stay awake while charging" never applies. Tell the
# battery service the panel runs on mains power with a full battery.
until service check battery | grep -q ': found'; do
    sleep 1
done

# Order matters: BatteryService shuts the device down when a present battery
# is at level 0 and not charging, so raise the level and report charging
# before marking the battery present.
dumpsys battery set level 100
dumpsys battery set status 2  # BatteryManager.BATTERY_STATUS_CHARGING
dumpsys battery set ac 1
dumpsys battery set present 1
