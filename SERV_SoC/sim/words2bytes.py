#!/usr/bin/env python3
"""Convert a 32-bit-word hex file (SERV's sw/*.hex) to serving's byte-per-line format."""
import sys

for line in open(sys.argv[1]):
    w = line.strip()
    if not w:
        continue
    v = int(w, 16)
    for i in range(4):
        print(f"{(v >> (8 * i)) & 0xFF:02X}")
