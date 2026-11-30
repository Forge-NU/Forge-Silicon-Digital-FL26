#!/usr/bin/env python3
"""Turn a flat binary into the hex file `serving` preloads: one byte per line, address 0 first.

Usage: makehex.py firmware.bin [memsize [reserved]] > firmware.hex
The image must leave the top `reserved` bytes free (default 256: SERV's registers live there
in `serving`).  The SRAM ASIC build's flash image uses reserved = 0.
"""
import sys

data = open(sys.argv[1], "rb").read()
memsize = int(sys.argv[2], 0) if len(sys.argv) > 2 else 8192
reserved = int(sys.argv[3], 0) if len(sys.argv) > 3 else 256
if len(data) > memsize - reserved:
    sys.exit(f"image is {len(data)} bytes; only {memsize - reserved} fit")
for b in data:
    print(f"{b:02X}")
