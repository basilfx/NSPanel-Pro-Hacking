#!/usr/bin/env bash

# Print the raw proximity and light counts of the panel's light and proximity
# sensor (an STK33xx, through sysfs, read-only), with the time since the first
# sample, from the panel's uptime. A sample takes about 0.4 s.
#
# Usage: proxlog.sh [samples]
#
# 100 samples unless given. Needs adb to the panel, as root through su.

set -euo pipefail

N=${1:-100}
D=/sys/bus/iio/devices/iio:device1

adb shell "su 0 sh -c 'for i in \$(seq 1 $N); do \
echo \$(cut -d\" \" -f1 /proc/uptime) \
\$(cat $D/in_proximity_raw) \$(cat $D/in_illuminance_raw); \
sleep 0.1; done'" |
    awk 'NR == 1 { t0 = $1 }
         { printf "%6.1f s  proximity %5d  light %5d\n", $1 - t0, $2, $3 }'
