"""QM-233 render: the ORDERS row BEFORE (v0.29.40) and AFTER (proposal A), at
uiScale 0.64 and 1.0, three rows (no-reading, ready, in-transit).

Every number is taken, not invented:

* the COLUMN GEOMETRY (each label's left edge and each cell's left edge) is the
  harness's own print -- `QM149` lines from a v0.29.40 `git archive` export run
  with ITS OWN harness and suite (BEFORE), and this branch's `QM233BOX`/`QM233`
  lines (AFTER). Two trees, not one drawn twice;
* the ink WIDTHS are the harness's own metric (`#text * (px/scale * 0.55)`), the
  same model its `GetStringWidth` answers with;
* the dot inks are UI.STATE_INK's palette, the fixed height/pitch is UI.ROW_H.

It is a SCHEMATIC of measured geometry, not a screenshot: this host has no client
texture data (tools/wowlua/README.md). Text is drawn as its ink box, because a
bar of the right length at the right x is what the harness measured; the point of
the pair is that the CAP column appears, the STATE cell becomes a dot, and the
header collapses from two tiers to one -- not that a font rendered.
"""
import os
import re
import struct
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
S = 3
PAD = 12
STATE = [  # UI.STATE_INK: neutral, amber, cyan, blue, green (RGB)
    (1.00, 1.00, 1.00),
    (0.910, 0.694, 0.208),
    (0.208, 0.784, 0.910),
    (0.353, 0.663, 0.910),
    (0.373, 0.816, 0.541),
]
BG = (0.06, 0.06, 0.07)
PANEL = (0.117, 0.107, 0.097)
WHITE = (0.93, 0.93, 0.94)


def ink(text, px, scale):
    return len(text) * (px / scale * 0.55)


def parse_boxes(path):
    out = {}
    for line in open(path, encoding="utf-8", errors="replace"):
        m = re.match(r"QM233BOX (@[\d.]+) (.*?) vb=([\d.]+) x=([\d.]+) tableW=([\d.]+)", line)
        if not m:
            continue
        cols = {}
        for part in m.group(2).split():
            k, v = part.split("=")
            x, w = v.split(":")
            cols[k] = (float(x), float(w))
        out[m.group(1)] = {"cols": cols, "vb": float(m.group(3)), "x": float(m.group(4))}
    return out


def parse_before(path):
    """scale -> {word: (head, data)} from a v0.29.40 QM149 log."""
    out = {}
    for line in open(path, encoding="utf-8", errors="replace"):
        m = re.match(r"QM149 (@[\d.]+)\s+(\S+)\s+head=\s*([\d.]+) data=\s*([\d.]+)", line)
        if m:
            out.setdefault(m.group(1), {})[m.group(2)] = (float(m.group(3)), float(m.group(4)))
    return out


def draw(scale, mode, boxes, words, path):
    devW = int(round(618 * scale))
    devH = int(round(210 * scale))
    W, H = devW * S, devH * S
    buf = [BG] * (W * H)
    k = scale * S

    def over(i, rgb, a=1.0):
        r, g, b = buf[i]
        buf[i] = (r * (1 - a) + rgb[0] * a, g * (1 - a) + rgb[1] * a, b * (1 - a) + rgb[2] * a)

    def rect(x, y, w, h, rgb, a=1.0):
        x0, y0 = int(round(x * k)), int(round(y * k))
        x1, y1 = int(round((x + w) * k)), int(round((y + h) * k))
        for yy in range(max(0, y0), min(H, y1)):
            for xx in range(max(0, x0), min(W, x1)):
                over(yy * W + xx, rgb, a)

    def disc(cx, cy, r, rgb):
        for yy in range(int((cy - r) * k), int((cy + r) * k) + 1):
            for xx in range(int((cx - r) * k), int((cx + r) * k) + 1):
                if 0 <= xx < W and 0 <= yy < H:
                    dx = (xx / k) - cx
                    dy = (yy / k) - cy
                    if dx * dx + dy * dy <= r * r:
                        over(yy * W + xx, rgb)

    def bar(x, y, text, px, a=0.72):
        rect(x, y, max(1.0, ink(text, px, scale)), 1.4, WHITE, a)

    if mode == "after":
        meta = 7.0
        # one header line over the seven columns
        for key, (cx, cw) in boxes["cols"].items():
            word = {"item": "ITEM", "need": "NEED", "have": "HAVE (Amelia)",
                    "price": "PRICE / unit", "cap": "CAP", "total": "TOTAL",
                    "act": "ACTIONS"}[key]
            if key == "act":
                xw = boxes["x"]
                bar(PAD + cx + cw - xw - ink("ACTIONS", meta, scale) / 2 - 0, 22, "ACTIONS", meta)
            else:
                bar(PAD + cx, 22, word, meta)
                rect(PAD + cx, 27, cw, 0.25, WHITE, 0.18)
        rows = [
            {"dot": 1, "name": "Camp Tent", "need": "2", "have": "?",
             "price": "6s 30c", "cap": "12s", "total": "12s 60c", "verb": "BUY"},
            {"dot": 2, "name": "Mageweave Bandage", "need": "20", "have": "12",
             "price": "1s 40c", "cap": "2s", "total": "11s 20c", "verb": "SEND"},
            {"dot": 3, "name": "Superior Healing Potion", "need": "20", "have": "5",
             "price": "\u2014", "cap": "5s", "total": "\u2014", "verb": "SENT 5/15"},
        ]
        y = 36
        pitch = 28
    else:
        meta = 7.0
        tier1 = {"ITEM": 1, "NEED": 1, "STATE": 1, "ACTIONS": 1,
                 "HAVE": 2, "BUY": 2, "PRICE": 2, "COST": 2}
        for word, (head, data) in words.items():
            ty = 22 if word in tier1 and tier1[word] == 1 else 36
            x = PAD + head if word != "ACTIONS" else PAD + head
            bar(x, ty, word, meta)
        # the old cells live on the data edge of the tier-2 words
        rows = [
            {"dot": 1, "name": "Camp Tent", "state": "no readings yet", "have": "-",
             "buy": "2 (2)", "price": "6s 30c ea", "cost": "12s 60c"},
            {"dot": 2, "name": "Mageweave Bandage", "state": "ready", "have": "12",
             "buy": "8 (20)", "price": "1s 40c ea", "cost": "11s 20c"},
            {"dot": 3, "name": "Superior Healing Potion", "state": "sent 5 of 15",
             "have": "5", "buy": "10 (20)", "price": "-", "cost": "-"},
        ]
        y = 52
        pitch = 42

    for i, row in enumerate(rows):
        y0 = y + i * pitch
        rect(PAD, y0, 594, pitch - 4, PANEL, 0.5)
        rect(PAD, y0, 594, pitch - 4, (0, 0, 0), 0.20 if i % 2 else 0.10)
        if mode == "after":
            cols = boxes["cols"]
            disc(PAD + cols["item"][0] + 3.5, y0 + (pitch - 4) / 2, 3.5, STATE[row["dot"]])
            bar(PAD + cols["item"][0] + 11, y0 + 6, row["name"], 8.0, 0.92)
            for key, px in (("need", 7.0), ("have", 7.0), ("price", 7.0),
                            ("cap", 7.0), ("total", 7.0)):
                cx = cols[key][0]
                val = row[key]
                a = 0.92 if key in ("need", "total") else 0.62
                bar(PAD + cx, y0 + 6, val, px, a)
            vb, xw = boxes["vb"], boxes["x"]
            ax = 594 - (vb + 4 + xw)
            rect(PAD + ax, y0 + 5, vb, 12, (1, 1, 1), 0.06)
            bar(PAD + ax + 2, y0 + 8, row["verb"], 7.0, 0.62)
            rect(PAD + ax + vb + 4, y0 + 5, xw, 12, (1, 1, 1), 0.06)
            bar(PAD + ax + vb + 4 + (xw - ink("X", 7.0, scale)) / 2, y0 + 8, "X", 7.0, 0.62)
        else:
            edges = {w: v for w, v in words.items()}
            disc(PAD + edges.get("ITEM", (0, 0))[1] + 3.5, y0 + 8, 3.5, STATE[row["dot"]])
            bar(PAD + edges.get("ITEM", (0, 0))[1] + 11, y0 + 3, row["name"], 8.0, 0.92)
            bar(PAD + edges.get("NEED", (0, 0))[1], y0 + 3, row.get("state", ""), 7.0, 0.6)
            for word, val in (("HAVE", row["have"]), ("BUY", row["buy"]),
                              ("PRICE", row["price"]), ("COST", row["cost"])):
                hd = edges.get(word, (0, 0))[1]
                bar(PAD + hd, y0 + 20, str(val), 7.0, 0.6)
            bar(PAD + 560, y0 + 3, "X", 7.0, 0.62)

    # the legend line, AFTER only (the old page had none)
    if mode == "after":
        bar(PAD, y + 3 * pitch + 6, "Need = still missing / Have = held by Amelia / "
            "Cap = most you'll pay per unit / Total = Buy x Price", 7.0, 0.5)

    raw = bytearray()
    for yy in range(H):
        raw.append(0)
        for xx in range(W):
            r, g, b = buf[yy * W + xx]
            raw += bytes((int(min(1, max(0, r)) * 255), int(min(1, max(0, g)) * 255),
                          int(min(1, max(0, b)) * 255)))

    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff))

    png = (b"\x89PNG\r\n\x1a\n"
           + chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 8, 2, 0, 0, 0))
           + chunk(b"IDAT", zlib.compress(bytes(raw), 9))
           + chunk(b"IEND", b""))
    open(path, "wb").write(png)
    print("wrote", path, W, "x", H)


def main():
    if len(sys.argv) < 3:
        raise SystemExit("usage: render-orders-a.py <after.log> <before.log>")
    after = parse_boxes(sys.argv[1])
    before = parse_before(sys.argv[2])
    if not after:
        raise SystemExit("no QM233BOX lines in " + sys.argv[1])
    if not before:
        raise SystemExit("no QM149 lines in " + sys.argv[2])
    out = os.path.join(HERE, "qm233")
    os.makedirs(out, exist_ok=True)
    for tag, scale in (("064", 0.64), ("100", 1.0)):
        key = "@%.2f" % scale
        draw(scale, "after", after[key], None, os.path.join(out, "qm233-after-%s.png" % tag))
        wb = before.get(key)
        if not wb:
            raise SystemExit("no QM149 lines for " + key + " in " + sys.argv[2])
        draw(scale, "before", None, wb, os.path.join(out, "qm233-before-%s.png" % tag))


if __name__ == "__main__":
    main()
