#!/system/bin/sh

# The panel's side of remote-update.sh, which copies it to the panel and runs
# it there as root. Writes only to a partition that Android does not use (no
# holders, not mounted), and reads every write back from the flash.
#
# Usage: remote-update-panel.sh <command> ...
#
#   write <partition> <file> <sha256>    partition <- file
#   copy <from> <to> <bytes> <sha256>    to <- the first bytes of from
#   hash <partition> <bytes>             sha256 of the partition's first bytes
#   confirm                              open and close the watchdog, which
#                                        ends a trial boot's 15 minutes

die() { echo "panel: $*" >&2; exit 1; }

dev() { readlink -f "/dev/block/by-name/$1"; }

unused() {
    d=$(dev "$1")
    [ -b "$d" ] || die "no partition $1"
    h=$(ls "/sys/class/block/${d##*/}/holders")
    [ -z "$h" ] || die "$1 (${d##*/}) is in use by $h"
    ! grep -q "^$d " /proc/mounts || die "$1 (${d##*/}) is mounted"
}

# fits <partition> <bytes>: whole sectors, within the partition.
fits() {
    d=$(dev "$1")
    size=$(( $(cat "/sys/class/block/${d##*/}/size") * 512 ))
    [ $(($2 % 512)) = 0 ] || die "$2 bytes is not whole sectors"
    [ "$2" -le "$size" ] || die "$2 bytes is more than $1 holds ($size)"
}

# checksum <partition> <bytes>, from the flash rather than the page cache
# (not "hash": mksh has an alias of that name, which goes before functions).
checksum() {
    d=$(dev "$1")
    blockdev --flushbufs "$d"
    head -c "$2" "$d" | sha256sum | cut -d' ' -f1
}

case "$1" in
write)
    p=$2 f=$3 sum=$4
    [ "$(sha256sum < "$f" | cut -d' ' -f1)" = "$sum" ] || die "$f does not match its sha256"
    unused "$p"
    bytes=$(stat -c %s "$f")
    fits "$p" "$bytes"
    echo "panel: writing $p ($bytes bytes)"
    dd if="$f" of="$(dev "$p")" bs=1M conv=notrunc,fsync 2>/dev/null || die "dd to $p failed"
    [ "$(checksum "$p" "$bytes")" = "$sum" ] || die "$p differs from $f after writing"
    echo "panel: $p written and read back"
    ;;
copy)
    from=$2 to=$3 bytes=$4 sum=$5
    [ $((bytes % 1048576)) = 0 ] || die "$bytes bytes is not whole MiB"
    unused "$to"
    fits "$from" "$bytes"
    fits "$to" "$bytes"
    [ "$(checksum "$from" "$bytes")" = "$sum" ] || die "$from does not match the sha256"
    echo "panel: copying $from to $to ($bytes bytes)"
    dd if="$(dev "$from")" of="$(dev "$to")" bs=1M count=$((bytes / 1048576)) \
        conv=notrunc,fsync 2>/dev/null || die "dd to $to failed"
    [ "$(checksum "$to" "$bytes")" = "$sum" ] || die "$to differs from $from after copying"
    echo "panel: $to written and read back"
    ;;
hash)
    checksum "$2" "$3"
    ;;
confirm)
    echo V > /dev/watchdog || die "cannot open the watchdog"
    echo "panel: watchdog closed, the trial stays"
    ;;
*)
    die "unknown command $1"
    ;;
esac
