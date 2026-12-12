#!/usr/bin/env python3
"""make the shipped mark art from the 128px master (QM-229).

The player picked the master (scratch/logo/A-bars-128.tga, "slab F"); this script
is how the two shipped files are derived from it, so the derivation is repeatable
and reviewable instead of two unexplained binaries:

    Media/FacteurIcon128.tga  -- the master itself (byte copy, 128x128 BGRA TGA)
    Media/FacteurIcon64.tga   -- the minimap icon: 64x64, box-filtered 2x2 down
                                 (the client draws it at 32 device px; a 64px
                                 source is the smallest that survives that draw
                                 without the sampler inventing pixels)

Everything else (the 32px icon and the 16px white glyph of QM-059) is retired:
nothing references them any more.

    python3 tools/media/mark.py [<master.tga>]

Writes into src/Facteur/Media/ next to this repo's tree. Pure stdlib: TGA type 2,
32-bit BGRA, top-left origin, descriptor 0x28 -- the shape the harness's TGA
reader pins (tools/harness/media.lua, `tgaHeader`).
"""
import os
import struct
import sys

FMT = '<BBBHHBHHHHBB'   # 18-byte TGA header


def read_tga(path):
    b = open(path, 'rb').read()
    (idlen, _cmt, itype, _cmo, _cml, _cmd,
     _xo, _yo, w, h, bpp, desc) = struct.unpack(FMT, b[:18])
    if itype != 2 or bpp != 32:
        raise SystemExit(f"{path}: expected a type-2 / 32-bit TGA, got type {itype} / {bpp}bpp")
    return w, h, bool(desc & 0x20), b[18 + idlen:]


def at(w, h, top, px, x, y):
    yy = y if top else (h - 1 - y)
    off = (yy * w + x) * 4
    return px[off:off + 4]        # BGRA, straight (not premultiplied) alpha


def write_tga(path, w, h, rows):
    hdr = struct.pack(FMT, 0, 0, 2, 0, 0, 0, 0, 0, w, h, 32, 0x28)
    with open(path, 'wb') as f:
        f.write(hdr)
        for row in rows:
            f.write(row)


def main(master):
    w, h, top, px = read_tga(master)
    if (w, h) != (128, 128):
        raise SystemExit(f"{master}: the master must be 128x128, got {w}x{h}")

    here = os.path.dirname(os.path.abspath(__file__))
    media = os.path.join(here, '..', '..', 'src', 'Facteur', 'Media')
    media = os.path.normpath(media)

    # 1) the master itself, byte for byte (the file the badge/collapse draw)
    master_out = os.path.join(media, 'FacteurIcon128.tga')
    open(master_out, 'wb').write(open(master, 'rb').read())
    print(f"wrote {master_out} (128x128, copy of {master})")

    # 2) the minimap icon: 2x2 box filter, straight alpha averaged with the
    #    colour (the ink is pure white, so averaging BGRA is exact here)
    half = 64
    rows = []
    for y in range(half):
        row = bytearray()
        for x in range(half):
            acc = [0, 0, 0, 0]
            for dy in (0, 1):
                for dx in (0, 1):
                    p = at(w, h, top, px, 2 * x + dx, 2 * y + dy)
                    for i in range(4):
                        acc[i] += p[i]
            row += bytes(v // 4 for v in acc)
        rows.append(bytes(row))
    out64 = os.path.join(media, 'FacteurIcon64.tga')
    write_tga(out64, half, half, rows)
    print(f"wrote {out64} (64x64, 2x2 box filter)")


if __name__ == '__main__':
    default = 'scratch/logo/A-bars-128.tga'
    src = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
        os.path.dirname(os.path.abspath(__file__)), '..', '..', default)
    main(os.path.normpath(src))
