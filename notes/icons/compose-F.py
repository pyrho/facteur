#!/usr/bin/env python3
"""Facteur icon, round: postal yellow disc, the La Poste letterform, one F.

The F is derived from the logo's own E (stem + top arm + middle arm, foot bar
removed), so the letterform and its italic slant are the real thing.
"""
import struct, pathlib, importlib.util

HERE = pathlib.Path(__file__).parent
spec = importlib.util.spec_from_file_location("bi", HERE / "build-icon.py")
bi = importlib.util.module_from_spec(spec); spec.loader.exec_module(bi)
spec2 = importlib.util.spec_from_file_location("ci", HERE / "compose-icon.py")

YELLOW = (255, 204, 0)
BLUE = (0, 35, 149)
BLACK = (11, 11, 11)

E_BOX = (1412, 1105, 1579, 1316)     # the E alone: the T's serifs touch it at x<=1404


def runs_in_row(rows, y, x0, x1):
    """Contiguous blue runs as (start, end) in a single row."""
    runs, start = [], None
    for x in range(x0, x1 + 1):
        i = x * 4
        blue = bi.is_blue(rows[y][i], rows[y][i + 1], rows[y][i + 2], rows[y][i + 3])
        if blue and start is None:
            start = x
        elif not blue and start is not None:
            runs.append((start, x - 1)); start = None
    if start is not None:
        runs.append((start, x1))
    return runs


def derive_F(rows):
    """E minus its foot bar: the stem is tracked along its italic slant and
    carried to the baseline; every arm below the middle one is dropped."""
    x0, y0, x1, y1 = E_BOX
    h = y1 - y0 + 1

    def runs(y):
        return runs_in_row(rows, y, x0, x1)

    # stem geometry from clean rows between the middle arm and the foot
    clean = [(y, runs(y)) for y in range(y0 + int(h * 0.55), y0 + int(h * 0.80))]
    clean = [(y, r[0]) for y, r in clean if len(r) == 1]
    if not clean:
        raise RuntimeError("no clean stem rows found — E_BOX is wrong")
    stem_w = int(sum(b - a + 1 for _, (a, b) in clean) / len(clean))
    # italic slope: how far the stem's left edge travels left per row
    ys = [y for y, _ in clean]
    xs = [a for _, (a, _) in clean]
    n = len(ys)
    mean_y = sum(ys) / n
    mean_x = sum(xs) / n
    denom = sum((y - mean_y) ** 2 for y in ys) or 1
    slope = sum((y - mean_y) * (x - mean_x) for y, x in zip(ys, xs)) / denom
    last_clean = clean[-1][0]

    def stem_left(y):
        return mean_x + slope * (y - mean_y)

    # the arms are the wide bands. The F keeps everything above the SECOND
    # arm (the middle one); below it, only the stem survives.
    bands, start = [], None
    for y in range(y0, y1 + 1):
        rs = runs(y)
        wide = bool(rs and (rs[0][1] - rs[0][0] + 1) > stem_w * 1.8)
        if wide and start is None:
            start = y
        elif not wide and start is not None:
            bands.append((start, y - 1)); start = None
    if start is not None:
        bands.append((start, y1))
    if len(bands) < 2:
        raise RuntimeError(f"expected >=2 arm bands, found {bands}")
    cut = bands[1][1] + 1          # first row below the middle arm

    glyph, cut_rows = [], 0
    for y in range(y0, y1 + 1):
        row = bytearray()
        left = stem_left(y)
        lo, hi = left - stem_w * 0.12, left + stem_w * 1.12
        for x in range(x0, x1 + 1):
            i = x * 4
            blue = bi.is_blue(rows[y][i], rows[y][i + 1], rows[y][i + 2], rows[y][i + 3])
            if blue and y >= cut:
                # below the last arm: only the stem survives, carried down its slant
                if lo <= x <= hi:
                    row += bytes((*BLUE, 255))
                else:
                    row += bytes((0, 0, 0, 0))
            elif blue:
                row += bytes((*BLUE, 255))
            else:
                row += bytes((0, 0, 0, 0))
        if y >= cut:
            cut_rows += 1
        glyph.append(bytes(row))
    print(f"F derived: stem {stem_w}px wide, slope {slope:+.2f} px/row, "
          f"foot cut from row {cut - y0} of {h} ({cut_rows} rows), last clean row {last_clean - y0}")
    return glyph, x1 - x0 + 1, h


def trim(glyph, w, h):
    """Crop to ink bounds so centring is optical, not canvas-based."""
    x_lo, x_hi, y_lo, y_hi = w, -1, h, -1
    for y in range(h):
        for x in range(w):
            if glyph[y][x * 4 + 3]:
                x_lo = min(x_lo, x); x_hi = max(x_hi, x)
                y_lo = min(y_lo, y); y_hi = max(y_hi, y)
    out = [glyph[y][x_lo * 4:(x_hi + 1) * 4] for y in range(y_lo, y_hi + 1)]
    return out, x_hi - x_lo + 1, y_hi - y_lo + 1


def ring(size, rim):
    """Black disc with a yellow disc inside it - a yellow coin with a black rim."""
    outer = disc(size, BLACK)
    inner_size = size - 2 * rim
    inner = disc(inner_size, YELLOW)
    for y in range(size):
        row = bytearray(outer[y])
        iy = y - rim
        if 0 <= iy < inner_size:
            irow = inner[iy]
            for x in range(inner_size):
                ix = x + rim
                a = irow[x * 4 + 3]
                if a:
                    j = ix * 4
                    if a == 255:
                        row[j:j + 4] = irow[x * 4:x * 4 + 4]
                    else:
                        inv = 255 - a
                        for c in range(3):
                            row[j + c] = (irow[x * 4 + c] * a + row[j + c] * inv) // 255
                        row[j + 3] = max(row[j + 3], a)
        outer[y] = bytes(row)
    return outer


def disc(size, colour, aa=3):
    rows, r = [], size / 2.0
    for y in range(size):
        row = bytearray()
        for x in range(size):
            hits = 0
            for sy in range(aa):
                for sx in range(aa):
                    px, py = x + (sx + 0.5) / aa, y + (sy + 0.5) / aa
                    if (px - r) ** 2 + (py - r) ** 2 <= r * r:
                        hits += 1
            row += bytes((*colour, int(255 * hits / (aa * aa))))
        rows.append(bytes(row))
    return rows


def resample(src, sw, sh, dw, dh):
    out = []
    for ty in range(dh):
        row = bytearray()
        for tx in range(dw):
            sx0, sy0 = tx * sw / dw, ty * sh / dh
            sx1, sy1 = (tx + 1) * sw / dw, (ty + 1) * sh / dh
            xf, xt = int(sx0), max(int(sx0) + 1, int(sx1 + 0.999))
            yf, yt = int(sy0), max(int(sy0) + 1, int(sy1 + 0.999))
            r = g = b = a = n = 0
            for sy in range(yf, min(yt, sh)):
                srow = src[sy]
                for sx in range(xf, min(xt, sw)):
                    i = sx * 4
                    r += srow[i]; g += srow[i + 1]; b += srow[i + 2]; a += srow[i + 3]; n += 1
            n = n or 1
            row += bytes((r // n, g // n, b // n, a // n))
        out.append(bytes(row))
    return out


def paste(dst, dw, dh, src, sw, sh, ox, oy):
    for y in range(sh):
        ty = oy + y
        if not (0 <= ty < dh):
            continue
        drow = bytearray(dst[ty]); srow = src[y]
        for x in range(sw):
            tx = ox + x
            if not (0 <= tx < dw):
                continue
            sa = srow[x * 4 + 3]
            if not sa:
                continue
            i = tx * 4
            if sa == 255:
                drow[i:i + 4] = srow[x * 4:x * 4 + 4]
            else:
                inv = 255 - sa
                for c in range(3):
                    drow[i + c] = (srow[x * 4 + c] * sa + drow[i + c] * inv) // 255
                drow[i + 3] = max(drow[i + 3], sa)
        dst[ty] = bytes(drow)


def make(size, glyph, gw, gh, height_frac=0.56):
    rim = max(2, int(size * 0.045))
    rows = ring(size, rim)
    th = int(size * height_frac)
    tw = max(1, round(gw * th / gh))
    scaled = resample(glyph, gw, gh, tw, th)
    ox, oy = (size - tw) // 2, (size - th) // 2
    paste(rows, size, size, scaled, tw, th, ox, oy)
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
    w, h, rows = bi.read_png(bi.REF)
    glyph, gw, gh = derive_F(rows)
    glyph, gw, gh = trim(glyph, gw, gh)
    print(f"F ink box: {gw}x{gh}")
    for size in (128, 64, 32):
        icon = make(size, glyph, gw, gh)
        bi.write_png(HERE / f"icon-F-{size}.png", size, size, icon)
        print(f"wrote icon-F-{size}.png")
    write_tga(HERE / "FacteurIcon64.tga", 64, make(64, glyph, gw, gh))
    write_tga(HERE / "FacteurIcon32.tga", 32, make(32, glyph, gw, gh))
    print("wrote FacteurIcon64.tga / FacteurIcon32.tga (round F)")


if __name__ == "__main__":
    main()
