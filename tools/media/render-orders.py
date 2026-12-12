"""QM-229 render: the Orders header row + the collapsed mark, BEFORE (0.29.39)
and AFTER, at uiScale 0.64 and 1.0.

Every number is taken, not invented:

* the LAYOUT is the harness's own print (`orders.lua` block [22]
  `QM149 <scale> <word> head=.. data=..`, the page's real anchors at that
  scale) -- the BEFORE images are drawn from a log of **main@91f6ec4's** own
  suite (a `git archive` export, run with its own harness), the AFTER images
  from this branch's, so the pair really shows two different trees;
* the ink alphas are Skin's retired (0.53, flat) and shipped (0.72,
  stripeOdd/Even) numbers;
* the F bitmap is the shipped 32-bit TGA (Media/FacteurIcon128.tga -- the 128px
  master) composited at the draw's own DEVICE size: 16 px for the header badge,
  32 px for the collapsed mark (Main.COLLAPSE_PHYS);

It is a schematic of measured geometry, not a screenshot: this host has no
client texture data (tools/wowlua/README.md). Two deliberate limits, so nobody
reads more out of the picture than is in it:

* ACTIONS is drawn as a centred word inside its own box, because that is where
  0.29.39 put it (a `ACT_W * 2 + ACT_GAP` box over the whole group) and where
  this branch puts it (a box as wide as the X or the word's ink, centred on the
  X). The BEFORE box width is that old constant; the AFTER box width is read
  back from the log -- `38 + 2 * (data - head)` is the label's box, since the
  log prints its left edge and the X's left edge.
* PRICE/COST keep the log's own edges on BOTH trees: the harness measured box
  edges then as now, and the player's own drift came from a page whose rows
  drew a narrower button group than the widest. That defect is pinned by
  `[22]/[24]` (label edge == cell edge at two widths, COST over the money), not
  by this picture.
"""
import os
import re
import struct
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
S = 3           # supersample: 3 device px per drawn px keeps the text blocks clean
ACT_W = 38      # Orders.lua ACT_W -- the X's own width
ACT_GAP = 4
OLD_ACT_BOX = ACT_W * 2 + ACT_GAP   # 0.29.39's ACTIONS box: the whole group
BADGE_PX = 16   # Main.MARK_PHYS
COLLAPSE_PX = 32  # Main.COLLAPSE_PHYS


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
    """scale -> {word: (head, data)} from the harness print (the page's anchors)."""
    out = {}
    for line in open(path, encoding='utf-8', errors='replace'):
        m = re.match(r'QM149 (@[\d.]+)\s+(\S+)\s+head=\s*([\d.]+) data=\s*([\d.]+)', line)
        if m:
            out.setdefault(m.group(1), {})[m.group(2)] = (float(m.group(3)), float(m.group(4)))
    return out


def act_box(words, before):
    """The ACTIONS box's width in UI units, and the word's left edge.

    BEFORE (0.29.39): one box over the whole button group, word centred.
    AFTER (this branch): the box is the X's width or the word's ink, centred on
    the X -- both numbers are in the log as `head` (box left) and `data` (the X's
    left edge), so the width is recovered rather than guessed.
    """
    head, data = words['ACTIONS']
    if before:
        return OLD_ACT_BOX, head
    return ACT_W + 2 * max(0.0, data - head), head


def draw(scale, words, master, dim, striped, path, before):
    devW = int(round(618 * scale))
    devH = int(round(160 * scale))
    W, H = devW * S, devH * S
    buf = [(0.07, 0.065, 0.055)] * (W * H)          # Skin fallback ground
    k = scale * S                                   # UI unit -> buffer px

    # the header band: the strip the badge sits in (Skin.HeaderBar's rect)
    for y in range(int(2 * k), int(36 * k)):
        for x in range(0, W):
            over(buf, y * W + x, (0.117, 0.107, 0.097), 0.6)

    # the two header tiers: words at their anchor, on tiers 1 and 2
    tier1 = {'ITEM', 'NEED', 'STATE', 'ACTIONS'}
    actW, actLeft = act_box(words, before)
    for word, (head, data) in words.items():
        ty = 26 if word in tier1 else 44
        ink = int(len(word) * 7.4 * scale * S * 0.6)
        left = head
        if word == 'ACTIONS':
            # a CENTRED word inside its box -- that is the label's own JustifyH
            left = head + (actW - ink / k) / 2
        for dx in range(0, ink, 2):
            for dy in range(0, int(6 * k)):
                x = int(12 * k + left * k) + dx
                y = int(ty * k) + dy
                if 0 <= x < W and 0 <= y < H:
                    over(buf, y * W + x, (1, 1, 1), 0.72)
        # the data's left edge: a 1 px witness line down the row
        xd = int(12 * k + data * k)
        for y in range(int(52 * k), int(96 * k)):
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

    # the header badge: MARK_PHYS device px from the 128px master, 1:1
    bmp = box(master, BADGE_PX)
    mx, my = int(3 * S), int(4 * S)
    for y in range(BADGE_PX * S):
        for x in range(BADGE_PX * S):
            b, g, r, a = bmp[y // S][x // S]
            idx = (my + y) * W + (mx + x)
            if a and 0 <= idx < len(buf):
                over(buf, idx, (r / 255, g / 255, b / 255), a / 255)

    # the collapsed mark: COLLAPSE_PHYS device px from the same master, 1:1.
    # Main.BuildCollapseButton sizes it `ceil(PhysPx(COLLAPSE_PHYS))` UI units,
    # i.e. exactly 32 device px at every uiScale -- the same quad the player sees
    # when the window is collapsed, drawn here on its own ground so the pair can
    # be compared without the page behind it.
    mark = box(master, COLLAPSE_PX)
    base = int(112 * k)
    for y in range(int(COLLAPSE_PX * k), int((COLLAPSE_PX + 2) * k)):
        for x in range(int(20 * k), int((20 + COLLAPSE_PX + 40) * k)):
            if 0 <= x < W and 0 <= y < H:
                over(buf, y * W + x, (0.10, 0.10, 0.10), 0.85)
    for y in range(COLLAPSE_PX):
        for x in range(COLLAPSE_PX):
            b, g, r, a = mark[y][x]
            for sy in range(S):
                for sx in range(S):
                    idx = (base + y * S + sy) * W + (int(24 * k) + x * S + sx)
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
    if len(sys.argv) < 3:
        raise SystemExit(
            'usage: render-orders.py <after.log> <before.log>\n'
            '  after  = this branch:  node run.js <src> harness.lua orders.lua\n'
            '  before = a 0.29.39 tree (git archive <release>) run the same way;\n'
            '           the pair is only honest with TWO trees.')
    after = parse(sys.argv[1])
    before = parse(sys.argv[2])
    if not after:
        raise SystemExit('no QM149 lines in ' + sys.argv[1])
    if not before:
        raise SystemExit('no QM149 lines in ' + sys.argv[2])
    master = read_tga(os.path.join(REPO, 'src/Facteur/Media/FacteurIcon128.tga'))
    out = os.path.join(HERE, 'qm229')
    os.makedirs(out, exist_ok=True)
    for tag, scale in (('064', 0.64), ('100', 1.00)):
        key = '@%.2f' % scale
        wb = before.get(key) or next(iter(before.values()))
        wa = after.get(key) or next(iter(after.values()))
        draw(scale, wb, master, 0.53, False, os.path.join(out, 'qm229-before-%s.png' % tag), True)
        draw(scale, wa, master, 0.72, True, os.path.join(out, 'qm229-after-%s.png' % tag), False)


if __name__ == '__main__':
    main()
