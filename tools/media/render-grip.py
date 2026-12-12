"""QM-230 render: the window's bottom-right resize corner, BEFORE (0.29.39's
three 1 px hairlines) against AFTER (the solid stepped wedge, at rest and on
hover), at uiScale 0.64 and 1.0.

Every number is taken, not invented. The geometry comes from
`tools/media/grip-probe.lua` run against TWO different trees:

  * AFTER  -- this branch's `src/Facteur`;
  * BEFORE -- a `git archive` of the released tree (0.29.39), run through the
    same probe, so the old three-hairline glyph is measured off ITS own draw
    calls and not re-typed here.

The probe prints, per bar, its rect in DEVICE px off the window's bottom-right
corner (dx = how far its right edge sits inside the window, dy = how high its
bottom edge rides above the window's bottom, w, h) and the vertex colour alpha.
The only values this script supplies are the ones the addon does not state: the
window's own ground (C.bg 0.131/0.137/0.146 @0.94), the 1-UI-unit frame border
(C.border, white @0.10) and the desktop behind the corner.

Hover: the probe reads the RESTING paint. The hover panel is the same geometry
drawn at the pair's second state (`hot` = 1.0, the title band's primary ink,
printed by qm230.lua [4]), which is exactly what OnEnter repaints; the state
change itself is pinned by qm230.lua, not by this picture.

It is a schematic of measured geometry, not a screenshot: this host has no
client texture data (tools/wowlua/README.md). For the grip that limit costs
nothing -- the glyph is solid rectangles, no art, no font, no rotation -- so the
picture is the client's own draw calls rasterised into a pixel grid.
"""
import os
import re
import struct
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))

S = 8                 # subpixels per DEVICE px: whole-px edges stay crisp
PW = 26               # device px of window shown left of the corner
PH = 22               # ...and above it
M = 7                 # device px of desktop outside the corner
GAP = 10              # device px between panels
CAP = 24              # canvas px of caption band under the panels (7 rows * 2 + air)
TITLE = 0             # canvas px of a title band (0: each panel is captioned)
HOT = 1.0             # qm230.lua [4]: the hover alpha (the primary ink step)

BG = (0.131, 0.137, 0.146, 0.94)      # Main.C.bg, the window's ground
DESKTOP = (0.043, 0.045, 0.050)
BORDER_INK = (1.0, 1.0, 1.0, 0.10)    # Main.C.border
PAPER = (0.090, 0.095, 0.100)         # the page behind the panels

# 5x7 block glyphs: enough for the captions. `cell` DEVICE px per glyph pixel.
FONT = {
    '0': ("01110", "10001", "10011", "10101", "11001", "10001", "01110"),
    '1': ("00100", "01100", "00100", "00100", "00100", "00100", "01110"),
    '2': ("01110", "10001", "00001", "00010", "00100", "01000", "11111"),
    '3': ("11110", "00001", "00001", "01110", "00001", "00001", "11110"),
    '4': ("00010", "00110", "01010", "10010", "11111", "00010", "00010"),
    '5': ("11111", "10000", "11110", "00001", "00001", "10001", "01110"),
    '6': ("00110", "01000", "10000", "11110", "10001", "10001", "01110"),
    '9': ("01110", "10001", "10001", "01111", "00001", "00010", "01100"),
    '.': ("00000", "00000", "00000", "00000", "00000", "01100", "01100"),
    'A': ("01110", "10001", "10001", "11111", "10001", "10001", "10001"),
    'B': ("11110", "10001", "10001", "11110", "10001", "10001", "11110"),
    'C': ("01110", "10001", "10000", "10000", "10000", "10001", "01110"),
    'D': ("11110", "10001", "10001", "10001", "10001", "10001", "11110"),
    'E': ("11111", "10000", "10000", "11110", "10000", "10000", "11111"),
    'F': ("11111", "10000", "10000", "11110", "10000", "10000", "10000"),
    'H': ("10001", "10001", "10001", "11111", "10001", "10001", "10001"),
    'L': ("10000", "10000", "10000", "10000", "10000", "10000", "11111"),
    'N': ("10001", "11001", "10101", "10011", "10001", "10001", "10001"),
    'O': ("01110", "10001", "10001", "10001", "10001", "10001", "01110"),
    'R': ("11110", "10001", "10001", "11110", "10100", "10010", "10001"),
    'S': ("01111", "10000", "10000", "01110", "00001", "00001", "11110"),
    'T': ("11111", "00100", "00100", "00100", "00100", "00100", "00100"),
    'U': ("10001", "10001", "10001", "10001", "10001", "10001", "01110"),
    'V': ("10001", "10001", "10001", "10001", "10001", "01010", "00100"),
    'W': ("10001", "10001", "10001", "10101", "10101", "11011", "10001"),
    'X': ("10001", "01010", "00100", "00100", "00100", "01010", "10001"),
    ' ': ("00000", "00000", "00000", "00000", "00000", "00000", "00000"),
}

LINE = re.compile(r'QM230 @([\d.]+) count=(\d+)((?:\s+c\d+=[-\d.,]+)*)')


class Canvas(object):
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.px = [PAPER] * (w * h)

    def over(self, x, y, rgb, a):
        if not (0 <= x < self.w and 0 <= y < self.h) or a <= 0:
            return
        i = y * self.w + x
        r, g, b = self.px[i]
        self.px[i] = (r * (1 - a) + rgb[0] * a,
                      g * (1 - a) + rgb[1] * a,
                      b * (1 - a) + rgb[2] * a)

    def text(self, x0, y0, s, rgb=(0.82, 0.84, 0.86), cell=3):
        """5x7 block text with `cell` CANVAS px per glyph pixel (independent of S,
        so a caption costs the same however fine the patch is supersampled)."""
        cx = x0
        for ch in s:
            glyph = FONT.get(ch.upper(), FONT[' '])
            for row, bits in enumerate(glyph):
                for col, bit in enumerate(bits):
                    if bit == '1':
                        for dy in range(cell):
                            for dx in range(cell):
                                self.over(cx + col * cell + dx,
                                          y0 + row * cell + dy, rgb, 1.0)
            cx += 6 * cell


def parse(path):
    """scale -> (count, [dict(dx,dy,w,h,rgba)]) from the probe's own print."""
    out = {}
    for line in open(path, encoding='utf-8', errors='replace'):
        m = LINE.search(line)
        if not m:
            continue
        bars = []
        for part in m.group(3).split():
            vals = part.split('=')[1].split(',')
            bars.append({'dx': float(vals[0]), 'dy': float(vals[1]),
                         'w': float(vals[2]), 'h': float(vals[3]),
                         'rgba': tuple(float(v) for v in vals[4:8])})
        out['@' + m.group(1)] = (int(m.group(2)), bars)
    return out


def corner_patch(cv, ox, oy, scale, bars, hot=None):
    """One corner patch at (ox, oy) DEVICE px: the window's ground, its 1-UI-unit
    border and the grip's bars, composited at S subpixels per device px. (0,0) in
    the patch is the window's bottom-right corner: -u is left, +v is up."""
    pw, ph = PW + M, PH + M
    border = scale                      # 1 UI unit in device px
    for sy in range(ph * S):
        v = (ph - sy / S) - M
        for sx in range(pw * S):
            u = (sx / S) - PW
            x, y = ox + sx, oy + sy
            cv.over(x, y, DESKTOP, 1)
            if u <= 0 and v >= 0:
                cv.over(x, y, BG[:3], BG[3])
                if u > -border or v < border:
                    cv.over(x, y, BORDER_INK[:3], BORDER_INK[3])
    for bar in bars:
        alpha = hot if hot is not None else bar['rgba'][3]
        rgb = bar['rgba'][:3]
        u0, u1 = -(bar['dx'] + bar['w']), -bar['dx']
        v0, v1 = bar['dy'], bar['dy'] + bar['h']
        for sy in range(ph * S):
            v = (ph - sy / S) - M
            if not (v0 - 1e-9 <= v <= v1 + 1e-9):
                continue
            for sx in range(pw * S):
                u = (sx / S) - PW
                if u0 - 1e-9 <= u <= u1 + 1e-9:
                    cv.over(ox + sx, oy + sy, rgb, alpha)


def draw(scale, panels, path, title):
    pw, ph = PW + M, PH + M
    W = (pw * S) * len(panels) + GAP * S * (len(panels) - 1)
    H = TITLE + ph * S + CAP
    cv = Canvas(W, H)
    cv.text(2, 3, title, (0.92, 0.94, 0.96), 3)
    for i, (label, bars, over_alpha) in enumerate(panels):
        ox = i * (pw * S + GAP * S)
        oy = TITLE
        corner_patch(cv, ox, oy, scale, bars, over_alpha)
        cv.text(ox + 2, oy + ph * S + 4, label, (0.80, 0.82, 0.84), 2)

    raw = bytearray()
    for y in range(H):
        raw.append(0)
        for x in range(W):
            r, g, b = cv.px[y * W + x]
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
            'usage: render-grip.py <after.log> <before.log>\n'
            '  after  = this branch:  node run.js <src> harness.lua ../media/grip-probe.lua\n'
            '  before = a 0.29.39 tree (git archive <release>) run through the same probe;\n'
            '           the pair is only honest with TWO trees.')
    after = parse(sys.argv[1])
    before = parse(sys.argv[2])
    if not after:
        raise SystemExit('no QM230 lines in ' + sys.argv[1])
    if not before:
        raise SystemExit('no QM230 lines in ' + sys.argv[2])
    out = os.path.join(HERE, 'qm230')
    os.makedirs(out, exist_ok=True)
    for tag, key, scale in (('064', '@0.64', 0.64), ('100', '@1.0', 1.0)):
        bars_before = before[key][1]
        bars_after = after[key][1]
        label = '0.64' if tag == '064' else '1.0'
        print('%s: before %d bar(s), after %d bar(s)' % (tag, before[key][0], after[key][0]))
        draw(scale, [('V0.29.39 AT ' + label, bars_before, None)],
             os.path.join(out, 'qm230-before-%s.png' % tag), '')
        draw(scale, [('NEW AT ' + label + ' REST', bars_after, None),
                     ('NEW AT ' + label + ' HOVER', bars_after, HOT)],
             os.path.join(out, 'qm230-after-%s.png' % tag), '')
    print('after bars at 0.64:',
          [(round(b['dx'], 2), round(b['dy'], 2), round(b['w'], 2), round(b['h'], 2),
            b['rgba'][3]) for b in after['@0.64'][1]])


if __name__ == '__main__':
    main()
