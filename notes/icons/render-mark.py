#!/usr/bin/env python3
"""Plate-less Facteur mark for the UI header: the F alone, accent colour,
transparent ground, real antialiasing (supersampled, box-downsampled).

The minimap keeps the yellow badge; inside the window the mark is quiet: accent
ink on the header ground, no plate, no rim.
"""
import struct, pathlib, importlib.util

HERE = pathlib.Path(__file__).parent
_s = importlib.util.spec_from_file_location("r2", HERE / "render2.py")
r2 = importlib.util.module_from_spec(_s); _s.loader.exec_module(r2)
_s2 = importlib.util.spec_from_file_location("bi", HERE / "build-icon.py")
bi = importlib.util.module_from_spec(_s2); _s2.loader.exec_module(bi)

ACCENT = (79, 139, 189)          # ns.Skin.T.accent at 0.26.3: #4F8BBD


def mark(letter, size, ink, ss=8, height_frac=0.78):
    """The glyph alone, centred, with coverage antialiasing."""
    mask, mw, mh = letter
    S = size * ss
    th = int(S * height_frac)
    tw = max(1, round(mw * th / mh))
    glyph = r2.coverage(mask, mw, mh, tw, th)
    canvas = [bytearray(b"\x00\x00\x00\x00" * S) for _ in range(S)]
    ox, oy = (S - tw) // 2, (S - th) // 2
    for y in range(th):
        row = canvas[oy + y]
        srow = glyph[y]
        for x in range(tw):
            a = srow[x * 4 + 3]
            if not a:
                continue
            i = (ox + x) * 4
            row[i:i + 4] = bytes((*ink, a))
    out = []
    for ty in range(size):
        crow = bytearray()
        for tx in range(size):
            a_ = r_ = g_ = b_ = 0
            for sy in range(ty * ss, ty * ss + ss):
                srow = canvas[sy]
                for sx in range(tx * ss, tx * ss + ss):
                    a = srow[sx * 4 + 3]
                    if a:
                        r_ += srow[sx * 4] * a; g_ += srow[sx * 4 + 1] * a
                        b_ += srow[sx * 4 + 2] * a; a_ += a
            n = ss * ss
            if not a_:
                crow += b"\x00\x00\x00\x00"
            else:
                crow += bytes((r_ // a_, g_ // a_, b_ // a_, a_ // n))
        out.append(bytes(crow))
    return out


def write_tga(path, size, rows):
    header = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, size, size, 32, 0x28)
    body = bytearray()
    for row in rows:
        for x in range(size):
            i = x * 4
            body += bytes((row[i + 2], row[i + 1], row[i], row[i + 3]))
    pathlib.Path(path).write_bytes(header + bytes(body))


def main():
    thin, thick = r2.letter_masks()
    for size in (16, 32, 64):
        img = mark(thick, size, ACCENT, ss=16 if size <= 16 else 8)
        bi.write_png(HERE / f"facteur-mark-{size}.png", size, size, img)
        print(f"wrote facteur-mark-{size}.png")
    write_tga(HERE / "FacteurMark16.tga", 16, mark(thick, 16, ACCENT, ss=16))
    write_tga(HERE / "FacteurMark32.tga", 32, mark(thick, 32, ACCENT, ss=8))
    print("wrote FacteurMark16.tga / FacteurMark32.tga")

    # a 16x zoom of the 16 px mark, to judge it at the size the header draws
    w, h, rows = bi.read_png(HERE / "facteur-mark-16.png")
    z, out = 16, []
    for y in range(h):
        line = bytearray()
        for x in range(w):
            line += rows[y][x * 4:x * 4 + 4] * z
        for _ in range(z):
            out.append(bytes(line))
    bi.write_png(HERE / "facteur-mark-16-zoom.png", w * z, h * z, out)
    print("wrote facteur-mark-16-zoom.png")


if __name__ == "__main__":
    main()
