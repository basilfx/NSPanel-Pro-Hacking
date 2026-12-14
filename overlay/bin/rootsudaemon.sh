#!/system/bin/sh

# Stock NSPanel Pro 86P rootsudaemon.sh, carried over to the Android 11 GSI.
# Changes: dropped the SuperSU daemon start and the bare `su` (the GSI has its
# own su), and no longer starts the Zigbee host stack (zgateway, mosquitto)
# from /vendor/bin/siliconlabs_host; everything else is unchanged.

# Clear the disaster-recovery counter (user_reboot_count in vendor storage).
# Without this, U-Boot sends the panel to recovery after a few boots and
# recovery restores the stock firmware from the backup partitions.

logwrapper clean_vendor_storage 30 0 &

chmod 0777 /dev/snd/pcmC0D*
tinymix 1 1

# 485
echo 113 > /sys/class/gpio/export
echo out > /sys/class/gpio/gpio113/direction
chmod 0666 /sys/class/gpio/gpio113/value
echo 1 > /sys/class/gpio/gpio113/value

# RALAY1
echo 114 > /sys/class/gpio/export
echo out > /sys/class/gpio/gpio114/direction
chmod 0666 /sys/class/gpio/gpio114/value
echo 0 > /sys/class/gpio/gpio114/value

# RALAY2
echo 115 > /sys/class/gpio/export
echo out > /sys/class/gpio/gpio115/direction
chmod 0666 /sys/class/gpio/gpio115/value
echo 0 > /sys/class/gpio/gpio115/value

cp -rf /oem/frp /data/local/tmp/
chmod -R 777 /data/local/tmp/frp

ifconfig eth0 down
sleep 3
ifconfig eth0 up

sleep 30
