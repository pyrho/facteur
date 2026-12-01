#!/usr/bin/env python3
"""Analyse a generated logo candidate numerically: colours, ink components, ASCII.

Colour type 2 (RGB) and 6 (RGBA) both handled; interlaced refused.
"""
import struct, zlib, sys, pathlib


def read_png(path):
    d = pathlib.Path(path).read_bytes()
    assert d[:8] == b"\x89PNG\r\n\x1a\n"
    pos, ch = 8, {}
    while pos < len(d):
        ln = struct.unpack(">I", d[pos:pos + 4])[0]
        t = d[pos + 4:pos + 8].decode()
        ch[t] = ch.get(t, b"") + d[pos + 8:pos + 8 + ln]
        pos += 12 + ln
        if t == "IEND":
            break
    w, h, bd, ct, comp, filt, inter = struct.unpack(">IIBBBBB", ch["IHDR"][:13])
    assert bd == 8 and inter == 0 and ct in (2, 6), (bd, ct, inter)
    bpp = 4 if ct == 6 else 3
    raw = zlib.decompress(ch["IDAT"])
    stride = w * bpp
    out, prev, p = [], bytearray(stride), 0
    for _ in range(h):
        f = raw[p]; p += 1
        line = bytearray(raw[p:p + stride]); p += stride
        if f == 1:
            for i in range(bpp, stride):
                line[i] = (line[i] + line[i - bpp]) & 0xFF
        elif f == 2:
            for i in range(stride):
                line[i] = (line[i] + prev[i]) & 0xFF
        elif f == 3:
            for i in range(stride):
                a = line[i - bpp] if i >= bpp else 0
                line[i] = (line[i] + ((a + prev[i]) >> 1)) & 0xFF
        elif f == 4:
            for i in range(stride):
                a = line[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                line[i] = (line[i] + (a if (pa <= pb and pa <= pc) else (b if pb <= pc else c))) & 0xFF
        out.append(bytes(line)); prev = line
    if ct == 2:                       # widen to RGBA
        out = [b"".join(r[i:i + 3] + b"\xff" for i in range(0, len(r), 3)) for r in out]
    return w, h, out


def px(rows, x):
    return rows[x]


def classify(r, g, b):
    if b > 90 and r < 90 and g < 90:
        return "blue"
    if r > 200 and g > 150 and b < 130:
        return "yellow"
    if r < 70 and g < 70 and b < 70:
        return "black"
    if r > 230 and g > 230 and b > 230:
        return "white"
    return "other"


def main(path):
    w, h, rows = read_png(path)
    hist = {}
    for y in range(0, h, 3):
        r = rows[y]
        for x in range(0, w, 3):
            i = x * 4
            k = classify(r[i], r[i + 1], r[i + 2])
            hist[k] = hist.get(k, 0) + 1
    total = sum(hist.values()) or 1
    print(f"{pathlib.Path(path).name}: {w}x{h}")
    print("  colours:", ", ".join(f"{k} {v * 100 // total}%" for k, v in sorted(hist.items(), key=lambda kv: -kv[1])[:5]))

    # connected components of blue ink at quarter resolution
    step = max(1, w // 200)
    sw, sh = w // step, h // step
    mask = bytearray(sw * sh)
    for y in range(sh):
        r = rows[y * step]
        for x in range(sw):
            i = x * step * 4
            mask[y * sw + x] = 1 if classify(r[i], r[i + 1], r[i + 2]) == "blue" else 0
    seen = bytearray(sw * sh)
    comps = []
    for idx in range(sw * sh):
        if mask[idx] and not seen[idx]:
            stack, seen[idx] = [idx], 1
            x0 = x1 = idx % sw; y0 = y1 = idx // sw; n = 0
            while stack:
                c = stack.pop(); n += 1
                cx, cy = c % sw, c // sw
                x0, x1 = min(x0, cx), max(x1, cx)
                y0, y1 = min(y0, cy), max(y1, cy)
                for nx, ny in ((cx + 1, cy), (cx - 1, cy), (cx, cy + 1), (cx, cy - 1)):
                    if 0 <= nx < sw and 0 <= ny < sh:
                        ni = ny * sw + nx
                        if mask[ni] and not seen[ni]:
                            seen[ni] = 1; stack.append(ni)
            if n > sw * sh * 0.0005:
                comps.append((n, x0, y0, x1, y1))
    comps.sort(key=lambda c: -c[0])
    print(f"  blue components (quarter res, >0.05% area): {len(comps)}")
    for n, x0, y0, x1, y1 in comps[:5]:
        print(f"    area={n:6d} bbox=({x0},{y0})-({x1},{y1}) {x1-x0+1}x{y1-y0+1}")

    cols = 46
    sx = max(1, w // cols)
    sy = sx * 2
    print("  ink map (blue = #, yellow = ., anything else = ?):")
    for y in range(0, h, sy):
        line = ""
        for x in range(0, w, sx):
            i = x * 4
            k = classify(rows[y][i], rows[y][i + 1], rows[y][i + 2])
            line += "#" if k == "blue" else ("." if k == "yellow" else "?")
        print("   " + line)
    print()


if __name__ == "__main__":
    for p in sys.argv[1:]:
        main(p)
