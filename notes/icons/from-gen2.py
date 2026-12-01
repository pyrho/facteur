#!/usr/bin/env python3
"""Ship Krea's chosen badge: take her LETTERFORM, build the plate clean.

Krea fused the F's top arm to the outline, so connectivity cannot separate ink
from rim. Instead: the rim is everything within `rim` px of the plate box edge
(measured on a clean stretch), the letter is the dark ink that is not.
The plate itself is redrawn geometrically so the result is exact at 32 px.
"""
import struct, pathlib, importlib.util

HERE = pathlib.Path(__file__).parent
spec = importlib.util.spec_from_file_location("an", HERE / "analyze-gen.py")
an = importlib.util.module_from_spec(spec); spec.loader.exec_module(an)
spec2 = importlib.util.spec_from_file_location("bi", HERE / "build-icon.py")
bi = importlib.util.module_from_spec(spec2); spec2.loader.exec_module(bi)

SRC = pathlib.Path("C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/generated/images/"
                   "krea_krea-3_20261130_235137_946e8d14.png")
YELLOW = (255, 204, 0)
BLUE = (0, 35, 149)
BLACK = (11, 11, 11)


def extract_letter():
    w, h, rows = an.read_png(SRC)
    xs, ys = [], []
    for y in range(h):
        r = rows[y]
        for x in range(w):
            i = x * 4
            if an.classify(r[i], r[i + 1], r[i + 2]) == "yellow":
                xs.append(x); ys.append(y)
    x0, x1, y0, y1 = min(xs), max(xs), min(ys), max(ys)
    W, H = x1 - x0 + 1, y1 - y0 + 1
    print(f"plate box {W}x{H} at ({x0},{y0})")

    rim, midrow = 0, rows[(y0 + y1) // 2]
    for x in range(x1, x0, -1):          # from the right edge inward
        i = x * 4
        if midrow[i] + midrow[i + 1] + midrow[i + 2] < 330:
            rim += 1
        elif rim:
            break
    print(f"rim {rim}px ({rim * 100 // W}% of the width)")

    m = bytearray(W * H)
    for y in range(y0, y1 + 1):
        row = rows[y]
        for x in range(x0, x1 + 1):
            i = x * 4
            dark = row[i] + row[i + 1] + row[i + 2] < 330
            cx, cy = x - x0, y - y0
            near_edge = cx < rim + 3 or cx > W - rim - 4 or cy < rim + 3 or cy > H - rim - 4
            if dark and not near_edge:
                m[cy * W + cx] = 1
    lx0, lx1, ly0, ly1 = W, -1, H, -1
    for y in range(H):
        for x in range(W):
            if m[y * W + x]:
                lx0 = min(lx0, x); lx1 = max(lx1, x)
                ly0 = min(ly0, y); ly1 = max(ly1, y)
    lw, lh = lx1 - lx0 + 1, ly1 - ly0 + 1
    out = []
    for y in range(ly0, ly1 + 1):
        row = bytearray()
        for x in range(lx0, lx1 + 1):
            row += bytes((*BLUE, 255)) if m[y * W + x] else bytes((0, 0, 0, 0))
        out.append(bytes(row))
    print(f"letter {lw}x{lh} (ink {sum(m)}px)")
    return out, lw, lh


def plate(size, radius_frac=0.20, rim_frac=0.055):
    radius = int(size * radius_frac)
    rim = max(2, int(size * rim_frac))
    rows = []
    for y in range(size):
        row = bytearray()
        for x in range(size):
            cx = min(max(x + 0.5, radius), size - radius)
            cy = min(max(y + 0.5, radius), size - radius)
            edge = ((((x + 0.5) - cx) ** 2 + ((y + 0.5) - cy) ** 2) ** 0.5) - radius
            if edge > 0:
                row += bytes((0, 0, 0, 0))
            elif edge > -rim:
                row += bytes((*BLACK, 255))
            else:
                row += bytes((*YELLOW, 255))
        rows.append(bytes(row))
    return rows


def resample(src, sw, sh, dw, dh):
    out = []
    for ty in range(dh):
        row = bytearray()
        for tx in range(dw):
            r_ = g_ = b_ = a_ = n_ = 0
            sx0, sy0 = tx * sw / dw, ty * sh / dh
            sx1, sy1 = (tx + 1) * sw / dw, (ty + 1) * sh / dh
            for sy in range(int(sy0), min(max(int(sy0) + 1, int(sy1 + 0.999)), sh)):
                srow = src[sy]
                for sx in range(int(sx0), min(max(int(sx0) + 1, int(sx1 + 0.999)), sw)):
                    i = sx * 4
                    a = srow[i + 3]
                    if a:
                        r_ += srow[i]; g_ += srow[i + 1]; b_ += srow[i + 2]
                        a_ += a
                    n_ += 1
            cov = a_ / (255 * (n_ or 1))
            if cov < 0.45:
                row += bytes((0, 0, 0, 0))
            else:
                k = max(1, a_ // 255)
                row += bytes((r_ // k, g_ // k, b_ // k, 255))
        out.append(bytes(row))
    return out


def make(size, letter):
    glyph, gw, gh = letter
    rows = plate(size)
    th = int(size * 0.58)
    tw = max(1, round(gw * th / gh))
    scaled = resample(glyph, gw, gh, tw, th)
    ox, oy = (size - tw) // 2, (size - th) // 2
    for y in range(th):
        ty = oy + y
        if not (0 <= ty < size):
            continue
        drow = bytearray(rows[ty]); srow = scaled[y]
        for x in range(tw):
            tx = ox + x
            if not (0 <= tx < size) or not srow[x * 4 + 3]:
                continue
            i = tx * 4
            drow[i:i + 4] = srow[x * 4:x * 4 + 4]
        rows[ty] = bytes(drow)
    return rows


def write_tga(path, size, rows):
    header = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, size, size, 32, 0x28)
    body = bytearray()
    for row in rows:
        for x in range(size):
            i = x * 4
            body += bytes((row[i + 2], row[i + 1], row[i], row[i + 3]))
    pathlib.Path(path).write_bytes(header + bytes(body))


def main():
    letter = extract_letter()
    for size in (128, 64, 32):
        bi.write_png(HERE / f"facteur-krea-F-{size}.png", size, size, make(size, letter))
        print(f"wrote facteur-krea-F-{size}.png")
    write_tga(HERE / "FacteurIcon64.tga", 64, make(64, letter))
    write_tga(HERE / "FacteurIcon32.tga", 32, make(32, letter))
    print("wrote FacteurIcon64.tga / FacteurIcon32.tga")


if __name__ == "__main__":
    main()
