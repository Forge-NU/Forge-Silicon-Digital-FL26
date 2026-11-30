#!/usr/bin/env python3
"""Clean the Sky130_FILLGEN fill-only GDS before it is merged into the design.

fillgen.v08 (a "beta" deck) leaves two kinds of bad shapes in <top>.fill.gds.gz:
  * boundaries with fewer than 4 points (not legal GDS; large slivers along the die edge)
  * a few met5 fill rectangles closer than 1.6 um to each other corner to corner
    (DRC m5.fill.8: min spacing met5 fill to met5 fill)
This drops both: invalid boundaries on any layer, and of each too-close met5 fill pair the
one found second.  Every other record is copied unchanged.

Usage: gds_fillfix.py in.gds[.gz] out.gds[.gz]
"""
import gzip, math, struct, sys

M5, FILL_DT = 72, 99
M5_SPACE = 1600               # database units (1 nm): 1.6 um

src, dst = sys.argv[1], sys.argv[2]
op = lambda f, m: gzip.open(f, m) if f.endswith('.gz') else open(f, m)
data = op(src, 'rb').read()

def records(b):
    i = 0
    while i + 4 <= len(b):
        n, t = struct.unpack('>HH', b[i:i + 4])
        if n < 4:
            yield None, b[i:]            # end-of-file padding
            return
        yield t >> 8, b[i:i + n]
        i += n

def rect_gap(a, b):
    dx = max(b[0] - a[2], a[0] - b[2], 0)
    dy = max(b[1] - a[3], a[1] - b[3], 0)
    return math.hypot(dx, dy)

out = bytearray()
elem = None                              # records of the element being read
kept_m5 = {}                             # grid bucket -> list of kept met5 fill boxes
bucket = 10000                           # 10 um buckets
dropped_bad = dropped_m5 = 0
for rt, rec in records(data):
    if rt is None:
        out += rec
        break
    if rt == 0x08:                       # BOUNDARY: start buffering
        elem = [rec]; lay = dt = None; xy = None
        continue
    if elem is not None:
        elem.append(rec)
        if rt == 0x0D: lay = struct.unpack('>h', rec[4:6])[0]
        elif rt == 0x0E: dt = struct.unpack('>h', rec[4:6])[0]
        elif rt == 0x10: xy = struct.unpack('>%di' % ((len(rec) - 4) // 4), rec[4:])
        elif rt == 0x11:                 # ENDEL: decide
            keep = True
            pts = list(zip(xy[0::2], xy[1::2])) if xy else []
            if len(pts) < 4:
                keep = False; dropped_bad += 1
            elif lay == M5 and dt == FILL_DT:
                xs = [p[0] for p in pts]; ys = [p[1] for p in pts]
                box = (min(xs), min(ys), max(xs), max(ys))
                bx0, by0 = (box[0] - M5_SPACE) // bucket, (box[1] - M5_SPACE) // bucket
                bx1, by1 = (box[2] + M5_SPACE) // bucket, (box[3] + M5_SPACE) // bucket
                near = [k for i in range(bx0, bx1 + 1) for j in range(by0, by1 + 1)
                        for k in kept_m5.get((i, j), [])]
                # touching / overlapping shapes merge into one polygon: only a real gap counts
                if any(0 < rect_gap(box, k) < M5_SPACE for k in near):
                    keep = False; dropped_m5 += 1
                else:
                    for i in range(box[0] // bucket, box[2] // bucket + 1):
                        for j in range(box[1] // bucket, box[3] // bucket + 1):
                            kept_m5.setdefault((i, j), []).append(box)
            if keep:
                for r in elem: out += r
            elem = None
        continue
    out += rec

op(dst, 'wb').write(bytes(out))
print(f"gds_fillfix: dropped {dropped_bad} invalid boundaries, {dropped_m5} met5 fill too close")
