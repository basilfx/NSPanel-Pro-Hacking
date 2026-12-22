#!/system/bin/sh

# Bring-up: copy Android's logs to the kernel log, one line per write
# (/dev/kmsg refuses writes over 1 KiB), cut to 900 characters. Started on
# request only (start logcat_kmsg, init.nspanel.rc).

/system/bin/logcat -b main,system,crash -v threadtime | while IFS= read -r line; do
    echo "${line:0:900}" > /dev/kmsg
done
