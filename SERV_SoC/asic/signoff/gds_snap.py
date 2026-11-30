#!/usr/bin/env python3
"""Snap every coordinate in a GDS file to a grid (default 5 database units = 5 nm).

Used on the Sky130_FILLGEN output: fillgen.v08 writes a few poly fill squares into the
poly_diff_25 placeholder cell at off-grid positions (x.1b).  Both corners of each square are
off by the same amount, so snapping keeps the shapes' sizes.  Reads/writes .gds or .gds.gz.

Usage: gds_snap.py in.gds[.gz] out.gds[.gz] [grid]
"""
import gzip, struct, sys

src, dst = sys.argv[1], sys.argv[2]
grid = int(sys.argv[3]) if len(sys.argv) > 3 else 5
op = lambda f, m: gzip.open(f, m) if f.endswith('.gz') else open(f, m)
data = op(src, 'rb').read()
out = bytearray()
i = moved = 0
while i + 4 <= len(data):
    n, t = struct.unpack('>HH', data[i:i + 4])
    if n < 4:
        out += data[i:]          # end-of-file padding
        break
    rec = data[i:i + n]
    if t >> 8 == 0x10:           # XY record: 4-byte signed integers
        xy = struct.unpack('>%di' % ((n - 4) // 4), rec[4:])
        snapped = tuple(int(round(v / grid)) * grid for v in xy)
        if snapped != xy:
            moved += 1
            rec = rec[:4] + struct.pack('>%di' % len(snapped), *snapped)
    out += rec
    i += n
op(dst, 'wb').write(bytes(out))
print(f"gds_snap: {moved} XY records moved onto a {grid}-unit grid")
