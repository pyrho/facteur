#!/usr/bin/env python3
"""Re-render the Facteur mark with real antialiasing, in two weights.

The previous build tested each pixel's distance to the rounded-rect edge once, so
the plate/rim edges were binary per pixel -> jaggies at 32 px. Here everything is
rendered at SS x the target size and box-downsampled, which is what a proper
rasteriser does. The F comes from Krea's glyph (extract), optionally thickened by
a separable max-filter so the strokes survive the minimap draw.
"""
import struct, pathlib, importlib.util

HERE = pathlib.Path(__file__).parent
_s = importlib.util.spec_from_file_location("fg", HERE / "from-gen2.py")
fg = importlib.util.module_from_spec(_s); _s.loader.exec_module(fg)
_s2 = importlib.util.spec_from_file_location("bi", HERE / "build-icon.py")
bi = importlib.util.module_from_spec(_s2); _s2.loader.exec_module(bi)

YELLOW, BLUE, BLACK = (255, 204, 0), (0, 35, 149), (11, 11, 11)


def dilate(mask, w, h, k):
    """Separable max-filter: thickens the strokes by ~k pixels."""
    if k <= 0:
        return mask
    tmp = bytearray(w * h)
    for y in range(h):
        base = y * w
        for x in range(w):
            if mask[base + x]:
                lo, hi = max(0, x - k), min(w - 1, x + k)
                for i in range(lo, hi + 1):
                    tmp[base + i] = 1
    out = bytearray(w * h)
    for x in range(w):
        for y in range(h):
            if tmp[y * w + x]:
                lo, hi = max(0, y - k), min(h - 1, y + k)
                for i in range(lo, hi + 1):
                    out[i * w + x] = 1
    return out


def letter_masks():
    """Krea's F as a boolean mask at source resolution, thin and thick."""
    w, h, rows = fg.an.read_png(fg.SRC)
    xs, ys = [], []
    for y in range(h):
        r = rows[y]
        for x in range(w):
            i = x * 4
            if fg.an.classify(r[i], r[i + 1], r[i + 2]) == "yellow":
                xs.append(x); ys.append(y)
    x0, x1, y0, y1 = min(xs), max(xs), min(ys), max(ys)
    W, H = x1 - x0 + 1, y1 - y0 + 1
    rim = 0
    mid = rows[(y0 + y1) // 2]
    for x in range(x1, x0, -1):
        i = x * 4
        if mid[i] + mid[i + 1] + mid[i + 2] < 330:
            rim += 1
        elif rim:
            break
    m = bytearray(W * H)
    for y in range(y0, y1 + 1):
        row = rows[y]
        for x in range(x0, x1 + 1):
            i = x * 4
            if row[i] + row[i + 1] + row[i + 2] < 330:
                cx, cy = x - x0, y - y0
                if not (cx < rim + 3 or cx > W - rim - 4 or cy < rim + 3 or cy > H - rim - 4):
                    m[cy * W + cx] = 1
    lx0, lx1, ly0, ly1 = W, -1, H, -1
    for y in range(H):
        for x in range(W):
            if m[y * W + x]:
                lx0 = min(lx0, x); lx1 = max(lx1, x); ly0 = min(ly0, y); ly1 = max(ly1, y)
    lw, lh = lx1 - lx0 + 1, ly1 - ly0 + 1
    crop = bytearray(lw * lh)
    for y in range(lh):
        for x in range(lw):
            crop[y * lw + x] = m[(ly0 + y) * W + (lx0 + x)]
    thick = dilate(crop, lw, lh, 14)
    print(f"letter {lw}x{lh}; thick adds {sum(thick) - sum(crop)}px")
    return (crop, lw, lh), (thick, lw, lh)


def supersampled_plate(size, ss, radius_frac=0.20, rim_frac=0.055):
    S = size * ss
    radius = S * radius_frac
    rim = max(ss, S * rim_frac)
    rows = []
    for y in range(S):
        row = bytearray()
        py = y + 0.5
        for x in range(S):
            px = x + 0.5
            cx = min(max(px, radius), S - radius)
            cy = min(max(py, radius), S - radius)
            d = ((px - cx) ** 2 + (py - cy) ** 2) ** 0.5 - radius
            if d > 0:
                row += b"\x00\x00\x00\x00"
            elif d > -rim:
                row += bytes((*BLACK, 255))
            else:
                row += bytes((*YELLOW, 255))
        rows.append(bytes(row))
    return rows, S


def coverage(mask, mw, mh, dw, dh):
    """Box-coverage of a boolean mask -> RGBA rows of BLUE with alpha = coverage."""
    out = []
    for ty in range(dh):
        row = bytearray()
        sy0, sy1 = ty * mh / dh, (ty + 1) * mh / dh
        for tx in range(dw):
            sx0, sx1 = tx * mw / dw, (tx + 1) * mw / dw
            hit = tot = 0
            for sy in range(int(sy0), min(max(int(sy0) + 1, int(sy1 + 0.999)), mh)):
                base = sy * mw
                for sx in range(int(sx0), min(max(int(sx0) + 1, int(sx1 + 0.999)), mw)):
                    tot += 1
                    if mask[base + sx]:
                        hit += 1
            a = int(255 * hit / (tot or 1))
            row += bytes((*BLUE, a)) if a else b"\x00\x00\x00\x00"
        out.append(bytes(row))
    return out


def render(letter, size, ss=8, height_frac=0.58):
    mask, mw, mh = letter
    plate, S = supersampled_plate(size, ss)
    th = int(S * height_frac)
    tw = max(1, round(mw * th / mh))
    glyph = coverage(mask, mw, mh, tw, th)
    ox, oy = (S - tw) // 2, (S - th) // 2
    for y in range(th):
        ty = oy + y
        drow = bytearray(plate[ty]); srow = glyph[y]
        for x in range(tw):
            sa = srow[x * 4 + 3]
            if not sa:
                continue
            i = (ox + x) * 4
            if sa == 255:
                drow[i:i + 4] = srow[x * 4:x * 4 + 4]
            else:
                inv = 255 - sa
                for c in range(3):
                    drow[i + c] = (srow[x * 4 + c] * sa + drow[i + c] * inv) // 255
                drow[i + 3] = max(drow[i + 3], sa)
        plate[ty] = bytes(drow)
    # box downsample SS:1 -> real antialiasing
    out = []
    for ty in range(size):
        row = bytearray()
        for tx in range(size):
            r_ = g_ = b_ = a_ = 0
            for sy in range(ty * ss, ty * ss + ss):
                srow = plate[sy]
                for sx in range(tx * ss, tx * ss + ss):
                    i = sx * 4
                    a = srow[i + 3]
                    r_ += srow[i] * a; g_ += srow[i + 1] * a; b_ += srow[i + 2] * a
                    a_ += a
            n = ss * ss
            if a_ == 0:
                row += b"\x00\x00\x00\x00"
            else:
                row += bytes((r_ // a_, g_ // a_, b_ // a_, a_ // n))
        out.append(bytes(row))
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
    thin, thick = letter_masks()
    for name, letter in (("thin", thin), ("thick", thick)):
        for size in (128, 64, 32):
            img = render(letter, size, ss=8 if size <= 64 else 4)
            bi.write_png(HERE / f"facteur-aa-{name}-{size}.png", size, size, img)
            print(f"wrote facteur-aa-{name}-{size}.png")
        write_tga(HERE / f"FacteurIcon-{name}.tga", 32, render(letter, 32, ss=8))
        print(f"wrote FacteurIcon-{name}.tga (32x32, antialiased)")


if __name__ == "__main__":
    main()
