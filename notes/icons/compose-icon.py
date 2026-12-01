#!/usr/bin/env python3
"""Compose the Facteur icon from the REAL La Poste bird (extracted from the
reference PNG), then emit PNG previews and the TGAs the client actually reads.

Pure stdlib (zlib + struct). No PIL, no ImageMagick on this box.
"""
import struct, zlib, pathlib, importlib.util

HERE = pathlib.Path(__file__).parent
spec = importlib.util.spec_from_file_location("bi", HERE / "build-icon.py")
bi = importlib.util.module_from_spec(spec); spec.loader.exec_module(bi)

YELLOW = (255, 204, 0)
BLUE = (0, 35, 149)
BLACK = (11, 11, 11)

# the two components that make the bird, from the connected-component pass
BIRD_BOX = (1584, 1112, 2219, 1319)   # x0 pasted the 'E' edge (which ends at 1579)      # x0, y0, x1, y1


def bird_rgba(rows, box=BIRD_BOX):
    """The bird only: blue pixels kept, everything else transparent."""
    x0, y0, x1, y1 = box
    out = []
    for y in range(y0, y1 + 1):
        line = rows[y]
        row = bytearray()
        for x in range(x0, x1 + 1):
            i = x * 4
            r, g, b, a = line[i], line[i + 1], line[i + 2], line[i + 3]
            if bi.is_blue(r, g, b, a):
                row += bytes((*BLUE, 255))
            else:
                row += bytes((0, 0, 0, 0))
        out.append(bytes(row))
    return out, x1 - x0 + 1, y1 - y0 + 1


def resample(src, sw, sh, dw, dh):
    """Box-average down / bilinear up. Good enough for flat two-colour art."""
    out = []
    for ty in range(dh):
        row = bytearray()
        for tx in range(dw):
            r = g = b = a = 0
            n = 0
            # area covered in source coords
            sx0, sy0 = tx * sw / dw, ty * sh / dh
            sx1, sy1 = (tx + 1) * sw / dw, (ty + 1) * sh / dh
            x_from, x_to = int(sx0), max(int(sx0) + 1, int(sx1 + 0.999))
            y_from, y_to = int(sy0), max(int(sy0) + 1, int(sy1 + 0.999))
            for sy in range(y_from, min(y_to, sh)):
                srow = src[sy]
                for sx in range(x_from, min(x_to, sw)):
                    i = sx * 4
                    r += srow[i]; g += srow[i + 1]; b += srow[i + 2]; a += srow[i + 3]
                    n += 1
            n = n or 1
            row += bytes((r // n, g // n, b // n, a // n))
        out.append(bytes(row))
    return out


def plate(size, radius, rim, bg=YELLOW):
    rows = []
    for y in range(size):
        row = bytearray()
        for x in range(size):
            cx = min(max(x + 0.5, radius), size - radius)
            cy = min(max(y + 0.5, radius), size - radius)
            dist = (((x + 0.5) - cx) ** 2 + ((y + 0.5) - cy) ** 2) ** 0.5
            edge = dist - radius
            if edge > 0:
                row += bytes((0, 0, 0, 0))
            elif edge > -rim:
                row += bytes((*BLACK, 255))
            else:
                row += bytes((*bg, 255))
        rows.append(bytes(row))
    return rows


def paste(dst, dw, dh, src, sw, sh, ox, oy):
    """Alpha-composite src onto dst at integer offset."""
    for y in range(sh):
        ty = oy + y
        if not (0 <= ty < dh):
            continue
        drow = bytearray(dst[ty])
        srow = src[y]
        for x in range(sw):
            tx = ox + x
            if not (0 <= tx < dw):
                continue
            sa = srow[x * 4 + 3]
            if sa == 0:
                continue
            i = tx * 4
            if sa == 255:
                drow[i:i + 4] = srow[x * 4:x * 4 + 4]
            else:
                inv = 255 - sa
                for c in range(3):
                    drow[i + c] = (srow[x * 4 + c] * sa + drow[i + c] * inv) // 255
                drow[i + 3] = 255
        dst[ty] = bytes(drow)


def disc(size, colour, aa=2):
    """Anti-aliased filled circle."""
    rows = []
    r = size / 2.0
    for y in range(size):
        row = bytearray()
        for x in range(size):
            hits = 0
            for sy in range(aa):
                for sx in range(aa):
                    px, py = x + (sx + 0.5) / aa, y + (sy + 0.5) / aa
                    if (px - r) ** 2 + (py - r) ** 2 <= (r - 1) ** 2:
                        hits += 1
            a = int(255 * hits / (aa * aa))
            row += bytes((*colour, a))
        rows.append(bytes(row))
    return rows


def make_icon(size, bird, with_coin):
    radius = int(size * 0.22)
    rim = max(2, int(size * 0.055))
    rows = plate(size, radius, rim)

    bw = int(size * (0.72 if not with_coin else 0.66))
    bh = max(1, round(bird[2] * bw / bird[1]))
    scaled = resample(bird[0], bird[1], bird[2], bw, bh)
    if with_coin:
        ox = (size - bw) // 2
        oy = int(size * 0.20)
    else:
        ox = (size - bw) // 2
        oy = (size - bh) // 2
    paste(rows, size, size, scaled, bw, bh, ox, oy)

    if with_coin:
        cs = int(size * 0.30)
        coin = disc(cs, BLUE)
        paste(rows, size, size, coin, cs, cs, (size - cs) // 2, int(size * 0.52))
    return rows


def write_png(path, size, rows):
    bi.write_png(path, size, size, rows)


def write_tga(path, size, rows):
    """Uncompressed 32-bit BGRA TGA, top-left origin - what the client reads."""
    header = struct.pack("<BBBHHBHHHHBB",
                         0, 0, 2, 0, 0, 0, 0, 0, size, size, 32, 0x28)
    body = bytearray()
    for row in rows:
        for x in range(size):
            i = x * 4
            body += bytes((row[i + 2], row[i + 1], row[i], row[i + 3]))
    pathlib.Path(path).write_bytes(header + bytes(body))


def main():
    w, h, rows = bi.read_png(bi.REF)
    bird_rows, bw, bh = bird_rgba(rows)
    print(f"bird extracted {bw}x{bh} from the reference")
    for size in (128, 64, 32):
        icon = make_icon(size, (bird_rows, bw, bh), with_coin=False)
        write_png(HERE / f"icon-bird-{size}.png", size, icon)
        print(f"wrote icon-bird-{size}.png")
    for size in (128, 64, 32):
        icon = make_icon(size, (bird_rows, bw, bh), with_coin=True)
        write_png(HERE / f"icon-birdcoin-{size}.png", size, icon)
        print(f"wrote icon-birdcoin-{size}.png")
    # shippable textures
    write_tga(HERE / "FacteurIcon64.tga", 64, make_icon(64, (bird_rows, bw, bh), False))
    write_tga(HERE / "FacteurIcon32.tga", 32, make_icon(32, (bird_rows, bw, bh), False))
    print("wrote FacteurIcon64.tga / FacteurIcon32.tga")


if __name__ == "__main__":
    main()
