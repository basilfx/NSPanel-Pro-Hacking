#!/usr/bin/env python3

# Change the partition table of the Sonoff NSPanel Pro (Gen 1) from the
# stock layout to the one of the Android 17 port: the kernel and boot
# partitions become one boot partition of 64 MiB, and system becomes super.
# The other partitions keep their places, names and GUIDs.
#
# Usage: make-gpt.py check <gpt.bin>
#        make-gpt.py convert <gpt.bin> <out.bin>
#
#   gpt.bin  the first 34 sectors of the eMMC (protective MBR, GPT header and
#            partition entries), as read with rkdeveloptool
#   out.bin  the same, with the new layout
#
# check prints the layout of gpt.bin: "stock", "aosp" or "unknown". convert
# refuses anything but the stock layout. Only this primary GPT changes: the
# backup GPT of the stock firmware is not valid anyway (its header holds the
# bootloader's parameter text), and the bootloader and the kernel read the
# primary one.

import argparse
import struct
import sys
import zlib
from typing import NoReturn

SECTOR = 512
GPT_SECTORS = 34

# (name, first sector, last sector) of a partition.
Partition = tuple[str, int, int]

# The partitions, in the order of the partition entries.
STOCK: list[Partition] = [
    ("uboot", 16384, 24575),
    ("trust", 24576, 32767),
    ("misc", 32768, 40959),
    ("resource", 40960, 73727),
    ("kernel", 73728, 139263),
    ("boot", 139264, 204799),
    ("recovery", 204800, 335871),
    ("backup", 335872, 565247),
    ("security", 565248, 573439),
    ("cache", 573440, 1359871),
    ("system", 1359872, 4505599),
    ("metadata", 4505600, 4538367),
    ("vendor", 4538368, 5324799),
    ("oem", 5324800, 5849087),
    ("frp", 5849088, 5850111),
    ("smatek", 5850112, 5882879),
    ("keypart", 5882880, 5883391),
    ("STSN", 5883392, 5883903),
    ("stback", 5883904, 7981055),
    ("userdata", 7981056, 15269854),
]

AOSP: list[Partition] = [
    ("boot", 73728, 204799) if name == "boot" else
    ("super", first, last) if name == "system" else
    (name, first, last)
    for name, first, last in STOCK if name != "kernel"
]


def fail(message: str) -> NoReturn:
    sys.exit("error: " + message)


def read_gpt(path: str) -> tuple[bytearray, int, int]:
    """The GPT, checked, with the size and number of its partition entries."""
    with open(path, "rb") as f:
        raw = f.read()

    if len(raw) < GPT_SECTORS * SECTOR:
        fail(f"{path} is not {GPT_SECTORS} sectors")

    data = bytearray(raw[:GPT_SECTORS * SECTOR])

    if data[510:512] != b"\x55\xaa":
        fail(f"{path} has no protective MBR")

    header = data[SECTOR:2 * SECTOR]

    if header[0:8] != b"EFI PART":
        fail(f"{path} has no GPT header")

    size, crc = struct.unpack_from("<II", header, 12)
    check = bytearray(header[:size])
    check[16:20] = b"\0\0\0\0"

    if zlib.crc32(check) != crc:
        fail(f"the GPT header of {path} has a wrong checksum")

    lba, count, entry_size, entries_crc = struct.unpack_from("<QIII", header, 72)

    if lba != 2 or count * entry_size > (GPT_SECTORS - 2) * SECTOR:
        fail(f"the partition entries of {path} are not where expected")

    entries = data[2 * SECTOR:2 * SECTOR + count * entry_size]

    if zlib.crc32(entries) != entries_crc:
        fail(f"the partition entries of {path} have a wrong checksum")

    return data, entry_size, count


def layout(data: bytearray, entry_size: int, count: int) -> list[Partition]:
    """(name, first sector, last sector) of each used partition entry."""
    result: list[Partition] = []

    for i in range(count):
        entry = data[2 * SECTOR + i * entry_size:2 * SECTOR + (i + 1) * entry_size]

        if entry[0:16] == bytes(16):
            continue

        first, last = struct.unpack_from("<QQ", entry, 32)
        name = entry[56:128].decode("utf-16-le").rstrip("\0")
        result.append((name, first, last))

    return result


def name_of(layout_: list[Partition]) -> str:
    if layout_ == STOCK:
        return "stock"

    if layout_ == AOSP:
        return "aosp"

    return "unknown"


def convert(data: bytearray, entry_size: int, count: int) -> bytearray:
    """The stock GPT with the kernel and boot entries merged, system renamed."""
    base = 2 * SECTOR
    entries = [bytearray(data[base + i * entry_size:base + (i + 1) * entry_size])
               for i in range(count)]

    names = [name for name, _, _ in STOCK]
    kernel = entries[names.index("kernel")]
    boot = entries[names.index("boot")]
    system = entries[names.index("system")]

    # boot starts where kernel did, and keeps its own GUIDs and attributes.
    boot[32:40] = kernel[32:40]
    system[56:128] = "super".encode("utf-16-le").ljust(72, b"\0")

    del entries[names.index("kernel")]
    entries.append(bytearray(entry_size))

    new = bytearray(data)
    new[base:base + count * entry_size] = b"".join(entries)

    header = new[SECTOR:2 * SECTOR]
    size = struct.unpack_from("<I", header, 12)[0]
    struct.pack_into("<I", header, 88, zlib.crc32(new[base:base + count * entry_size]))
    header[16:20] = b"\0\0\0\0"
    struct.pack_into("<I", header, 16, zlib.crc32(header[:size]))
    new[SECTOR:2 * SECTOR] = header

    return new


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Change the partition table of the NSPanel Pro (Gen 1) "
                    "from the stock layout to the one of the Android 17 port.")

    commands = parser.add_subparsers(dest="command", required=True)

    check = commands.add_parser(
        "check", help='print the layout of a GPT: "stock", "aosp" or "unknown"')
    check.add_argument("gpt", metavar="gpt.bin",
                       help="the first 34 sectors of the eMMC")

    convert_ = commands.add_parser(
        "convert", help="write a GPT with the stock layout in the new layout")
    convert_.add_argument("gpt", metavar="gpt.bin",
                          help="the first 34 sectors of the eMMC, stock layout")
    convert_.add_argument("out", metavar="out.bin",
                          help="where to write the converted GPT")

    args = parser.parse_args()

    data, entry_size, count = read_gpt(args.gpt)
    current = name_of(layout(data, entry_size, count))

    if args.command == "check":
        print(current)
        return 0

    if current != "stock":
        fail(f"{args.gpt} has the {current} layout, not the stock one")

    new = convert(data, entry_size, count)

    if name_of(layout(new, entry_size, count)) != "aosp":
        fail("the converted GPT does not have the new layout")

    with open(args.out, "wb") as f:
        f.write(new)

    return 0


if __name__ == "__main__":
    sys.exit(main())
