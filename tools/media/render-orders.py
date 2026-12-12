"""QM-229 render: the Orders header row + the collapsed mark, BEFORE (0.29.39
tokens) and AFTER, at uiScale 0.64 and 1.0.

Honest labels: the LAYOUT numbers are the harness's own print (orders.lua block
[22] `QM149 <scale> <word> head=.. data=..`, i.e. the page's real anchors at that
scale), the ink alphas are Skin's retired (0.53, no stripe) and shipped (0.72,
stripeOdd/Even) numbers, and the F bitmap is the shipped 32-bit TGA composited at
the draw's own device size. It is a schematic of measured geometry, not a
screenshot: this host has no client texture data (tools/wowlua/README.md).
"""
import os
import re
import struct
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
S = 3           # supersample: 3 device px per drawn px keeps the text blocks clean


def read_tga(path):
    b = open(path, 'rb').read()
    idlen, _cmt, itype, _cmo, _cml, _cmd, _xo, _yo, w, h, bpp, desc = struct.unpack(
        '<BBBHHBHHHHBB', b[:18])
    return w, h, bool(desc & 0x20), b[18 + idlen:]


def px_at(t, x, y):
    w, h, top, px = t
    yy = y if top else (h - 1 - y)
    off = (yy * w + x) * 4
    return px[off], px[off + 1], px[off + 2], px[off + 3]  # B,G,R,A


def box(t, size):
    """nearest-sampled size x size RGBA rows from the master (a downscale)."""
    w, h, _top, _px = t
    out = []
    for y in range(size):
        row = []
        for x in range(size):
            row.append(px_at(t, min(w - 1, x * w // size), min(h - 1, y * h // size)))
        out.append(row)
    return out


def over(dst, i, rgb, a):
    r, g, b = dst[i]
    dst[i] = (r * (1 - a) + rgb[0] * a, g * (1 - a) + rgb[1] * a, b * (1 - a) + rgb[2] * a)


def parse(path):
    """scale -> {word: (head, data)} plus the page width, from the harness print."""
    out = {}
    for line in open(path, encoding='utf-8', errors='replace'):
        m = re.match(r'QM149 (@[\d.]+)\s+(\S+)\s+head=\s*([\d.]+) data=\s*([\d.]+)', line)
        if m:
            out.setdefault(m.group(1), {})[m.group(2)] = (float(m.group(3)), float(m.group(4)))
    return out


def draw(scale, words, master, dim, striped, path):
    pageW = 618 * scale / scale       # UI units (the page's own width)
    devW = int(round(618 * scale))
    devH = int(round(120 * scale))
    W, H = devW * S, devH * S
    buf = [(0.07, 0.065, 0.055)] * (W * H)          # Skin fallback ground
    k = scale * S                                   # UI unit -> buffer px

    # the two header tiers: words at their head x, on tiers 1 and 2
    tier1 = {'ITEM', 'NEED', 'STATE', 'ACTIONS'}
    for word, (head, data) in words.items():
        ty = 26 if word in tier1 else 44
        for dx in range(0, int(len(word) * 7.4 * scale * S * 0.6), 2):
            for dy in range(0, int(6 * k)):
                x = int(12 * k + head * k) + dx
                y = int(ty * k) + dy
                if 0 <= x < W and 0 <= y < H:
                    over(buf, y * W + x, (1, 1, 1), 0.72)
        # the data's left edge: a 1 px witness line down the row
        xd = int(12 * k + data * k)
        for y in range(int(56 * k), int(96 * k)):
            if 0 <= xd < W:
                over(buf, y * W + xd, (0.35, 0.65, 1.0), 0.9)

    # two rows: their ground (panelAlt .5 + the stripe) and their values at `dim`
    for i in range(2):
        y0 = int((60 + i * 20) * k)
        y1 = int((78 + i * 20) * k)
        for y in range(y0, y1):
            for x in range(int(12 * k), int(W - 12 * k)):
                over(buf, y * W + x, (0.117, 0.107, 0.097), 0.5)          # panelAlt .5
                if striped:
                    over(buf, y * W + x, (0, 0, 0), 0.10 if i % 2 == 0 else 0.20)
        for (word, (head, data)) in words.items():
            if word in tier1:
                continue
            for dx in range(0, int(len(word) * 7.4 * scale * S * 0.6), 2):
                for dy in range(0, int(5 * k)):
                    x = int(12 * k + data * k) + dx
                    y = y0 + 2 + dy
                    if 0 <= x < W and 0 <= y < H:
                        over(buf, y * W + x, (1, 1, 1), dim)

    # the badge: 16 physical px from the 128px master
    bmp = box(master, 16)
    mx, my = int(3 * S), int(4 * S)
    for y in range(16 * S):
        for x in range(16 * S):
            b, g, r, a = bmp[y // S][x // S]
            idx = (my + y) * W + (mx + x)
            if a and 0 <= idx < len(buf):
                over(buf, idx, (r / 255, g / 255, b / 255), a / 255)

    raw = bytearray()
    for y in range(H):
        raw.append(0)
        for x in range(W):
            r, g, b = buf[y * W + x]
            raw += bytes((int(min(1, max(0, r)) * 255), int(min(1, max(0, g)) * 255),
                          int(min(1, max(0, b)) * 255)))

    def chunk(tag, data):
        return (struct.pack('>I', len(data)) + tag + data
                + struct.pack('>I', zlib.crc32(tag + data) & 0xffffffff))

    png = (b'\x89PNG\r\n\x1a\n'
           + chunk(b'IHDR', struct.pack('>IIBBBBB', W, H, 8, 2, 0, 0, 0))
           + chunk(b'IDAT', zlib.compress(bytes(raw), 9))
           + chunk(b'IEND', b''))
    open(path, 'wb').write(png)
    print('wrote', path, W, 'x', H)


def main():
    log = sys.argv[1] if len(sys.argv) > 1 else '/tmp/orders.log'
    words = parse(log)
    if not words:
        raise SystemExit('no QM149 lines in ' + log)
    master = read_tga(os.path.join(REPO, 'src/Facteur/Media/FacteurIcon128.tga'))
    out = os.path.join(HERE, 'qm229')
    os.makedirs(out, exist_ok=True)
    for tag, scale in (('064', 0.64), ('100', 1.00)):
        key = '@%.2f' % scale
        w = words.get(key) or next(iter(words.values()))
        draw(scale, w, master, 0.53, False, os.path.join(out, 'qm229-before-%s.png' % tag))
        draw(scale, w, master, 0.72, True, os.path.join(out, 'qm229-after-%s.png' % tag))


if __name__ == '__main__':
    main()
