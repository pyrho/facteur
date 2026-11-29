"""qm013-preview.py -- draw a preview of the Quartermaster windows from the
skin tokens in src/Quartermaster/UI/Skin.lua.

THIS IS NOT AN IN-GAME SCREENSHOT. It is a mock rendered from the token table,
so the palette and the structure can be reviewed before a /reload; the client
is the only place that settles fonts and real pixel snapping. The token values
are parsed out of Skin.lua, so this cannot drift from the shipped colours.

    python tools/qm013-preview.py notes/QM-013-preview.png
"""
import math
import re
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
SKIN = ROOT / "src" / "Quartermaster" / "UI" / "Skin.lua"

# ---------------------------------------------------------------- tokens
TEXT = SKIN.read_text(encoding="utf-8")
TOK = {}
for m in re.finditer(r"^\s{4}(\w+)\s*=\s*hex\(\"#([0-9a-fA-F]{6,8})\"\)", TEXT, re.M):
    name, h = m.group(1), m.group(2)
    a = int(h[6:8], 16) / 255 if len(h) == 8 else 1.0
    TOK[name] = (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16), a)
assert len(TOK) >= 20, TOK
VERSION = re.search(r'ns\.version = "([^"]+)"', (ROOT / "src/Quartermaster/Core/Core.lua").read_text(encoding="utf-8")).group(1)

S = 2  # supersample


def px(v):
    return int(round(v * S))


def font(size, bold=False):
    for name in (("segoeuib.ttf" if bold else "segoeui.ttf"), "arialbd.ttf" if bold else "arial.ttf"):
        p = Path(r"C:\Windows\Fonts") / name
        if p.exists():
            return ImageFont.truetype(str(p), px(size))
    return ImageFont.load_default()


def _rgb(col):
    """0..1 floats or 0..255 ints -> an RGBA int tuple PIL accepts."""
    if max(col[:3]) <= 1.0:
        return tuple(int(round(c * 255)) for c in col[:3])
    return tuple(int(round(c)) for c in col[:3])


def layer(size, col, alpha=None):
    """A texture the way WoW draws one: colour * its own alpha."""
    a = (col[3] if len(col) > 3 else 1.0) if alpha is None else alpha
    r, g, b = _rgb(col)
    img = Image.new("RGBA", (px(size[0]), px(size[1])), (r, g, b, int(round(a * 255))))
    return img


def paste(base, img, xy):
    base.alpha_composite(img, (px(xy[0]), px(xy[1])))


def text(draw, xy, s, size, col, bold=False, anchor="la"):
    draw.text((px(xy[0]), px(xy[1])), s, font=font(size, bold), fill=_rgb(col), anchor=anchor)


def over(dst, src):
    dst.alpha_composite(src)


def box(base, xy, wh, col, alpha=None):
    paste(base, layer(wh, col, alpha), xy)


def hairline_border(base, xy, wh, col):
    x, y = xy
    w, h = wh
    t = max(1, px(1))
    box(base, (x, y), (w, t), col)
    box(base, (x, y + h - t), (w, t), col)
    box(base, (x, y), (t, h), col)
    box(base, (x + w - t, y), (t, h), col)


def accent_rule(base, xy, w, col):
    box(base, xy, (w, 1), col)


# ------------------------------------------------------------ background
def game_backdrop(w, h):
    img = Image.new("RGBA", (px(w), px(h)), (14, 20, 16, 255))
    d = ImageDraw.Draw(img)
    for i in range(px(h)):
        k = i / px(h)
        d.line([(0, i), (px(w), i)], fill=(int(16 + 10 * k), int(24 + 12 * k), int(18 + 8 * k), 255))
    # a mailbox, so the window reads as "at the mailbox" like the card asks
    mx, my, mw, mh = px(w - 150), px(h - 250), px(96), px(120)
    d.rounded_rectangle([mx, my, mx + mw, my + mh], radius=px(6), fill=(74, 56, 38, 255), outline=(120, 94, 60, 255), width=px(2))
    d.rectangle([mx + mw // 3, my + mh, mx + 2 * mw // 3, my + mh + px(90)], fill=(66, 48, 32, 255))
    d.rectangle([mx + px(18), my + px(26), mx + mw - px(18), my + px(34)], fill=(30, 22, 14, 255))
    return img


# ------------------------------------------------------------ the /qm window
def main_window():
    W, H = 620, 560
    frame = Image.new("RGBA", (px(W), px(H)), (0, 0, 0, 0))
    box(frame, (0, 0), (W, H), TOK["bg"])
    hairline_border(frame, (0, 0), (W, H), TOK["border"])

    # title band 38 + catch-light + accent rule
    box(frame, (1, 1), (W - 2, 37), TOK["panel"])
    box(frame, (1, 1), (W - 2, 1), TOK["catch"])
    accent_rule(frame, (1, 38), W - 2, TOK["accentRule"])

    d = ImageDraw.Draw(frame)
    text(d, (16, 19), "Quartermaster", 15, TOK["text"], bold=True, anchor="lm")
    # version chip
    cw, ch = 58, 16
    cx = W - 34 - cw
    box(frame, (cx, 11), (cw, ch), TOK["panelAlt"], 0.9)
    hairline_border(frame, (cx, 11), (cw, ch), TOK["rowLine"])
    text(d, (cx + cw / 2, 19), "v" + VERSION, 9, TOK["textMuted"], anchor="mm")
    # close box
    text(d, (W - 22, 19), "X", 12, TOK["textMuted"], anchor="mm")

    # summary line
    text(d, (16, 44), "14 stacks \u00b7 6 keep \u00b7 mail to Coppergate, Brigid \u00b7 no mailbox open (Fill mail needs one)",
         10, TOK["textDim"])

    # filter row: input box + mute chips
    fx, fy, fw, fh = 16, 62, 250, 22
    box(frame, (fx, fy), (fw, fh), TOK["footer"])
    hairline_border(frame, (fx, fy), (fw, fh), TOK["border"])
    text(d, (fx + 8, fy + fh / 2), "filter items", 10, TOK["textMuted"], anchor="lm")
    chipcol = {"keep": (0.30, 0.83, 0.30), "mail": (1.0, 0.82, 0.0), "auction": (0.42, 0.85, 0.60)}
    x = fx + fw + 12
    for key, label in (("keep", "KEEP"), ("mail", "MAIL"), ("auction", "AH"), ("vendor", "VEND"), ("look", "LOOK")):
        c = chipcol.get(key, (0.64, 0.65, 0.66))
        box(frame, (x, fy), (44, 18), c, 0.16)
        hairline_border(frame, (x, fy), (44, 18), TOK["border"])
        text(d, (x + 22, fy + 9), label, 9, c, anchor="mm")
        x += 50

    # the list: section header + six rows, alternating bands
    y = 92
    hx, hw, hh = 0, 592, 24
    base_x = 16
    # section header "Keep (1)"
    box(frame, (base_x, y), (hw, hh), TOK["panelAlt"])
    text(d, (base_x + 10, y + hh / 2), "Keep", 11, TOK["text"], bold=True, anchor="lm")
    badge_w = 22
    bx = base_x + 46
    box(frame, (bx, y + 5), (badge_w, 14), TOK["badge"])
    text(d, (bx + badge_w / 2, y + 12), "(1)", 9, TOK["textDim"], anchor="mm")
    accent_rule(frame, (base_x + 10, y + hh - 1), hw - 20, TOK["accentRule"])
    y += hh

    rows = [
        ("Keep", "Soulbound Plate", "\u00d71", "an upgrade for this toon", (0.639, 0.208, 0.933)),
        ("Mail", "Light Leather", "\u00d73", "Brigid is the leatherworker", (0.0, 0.439, 0.867)),
        ("Mail", "Copper Ore", "\u00d72", "Brigid is the blacksmith", (1.0, 1.0, 1.0)),
        ("AH", "Linen Cloth", "\u00d76", "sells over the vendor price", (1.0, 1.0, 1.0)),
        ("VEND", "Tattered Rag", "", "no toon needs it", (1.0, 1.0, 1.0)),
        ("LOOK", "Weathered Axe", "", "unjudged", (1.0, 1.0, 1.0)),
    ]
    for i, (tag, name, count, reason, quality) in enumerate(rows):
        ry = y + i * 28
        if i % 2 == 1:
            box(frame, (base_x, ry), (hw, 28), TOK["stripe"])
        if i == 2:  # one hovered row, to show the wash
            box(frame, (base_x, ry), (hw, 28), TOK["hover"])
        # quality-bordered icon
        box(frame, (base_x + 6, ry + 6), (16, 16), (30, 30, 34))
        hairline_border(frame, (base_x + 6, ry + 6), (16, 16), quality if quality[0] + quality[1] + quality[2] > 0.2 else TOK["border"])
        text(d, (base_x + 30, ry + 14), name, 11, TOK["text"], anchor="lm")
        if count:
            text(d, (base_x + 30 + len(name) * 6 + 8, ry + 14), count, 9, TOK["textMuted"], anchor="lm")
        text(d, (base_x + 300, ry + 14), reason, 9, TOK["textDim"], anchor="lm")
        # verdict chip
        cx2 = base_x + hw - 54
        box(frame, (cx2, ry + 5), (44, 18), TOK["panelAlt"])
        hairline_border(frame, (cx2, ry + 5), (44, 18), TOK["border"])
        color = {"Keep": (0.30, 0.83, 0.30), "Mail": (1.0, 0.82, 0.0), "AH": (0.42, 0.85, 0.60),
                 "VEND": (0.64, 0.65, 0.66), "LOOK": (0.48, 0.49, 0.51)}[tag]
        box(frame, (cx2, ry + 5), (44, 18), color, 0.16)
        text(d, (cx2 + 22, ry + 14), tag.upper(), 9, color, anchor="mm")

    # footer band + buttons
    foot_h = 56
    fy2 = H - foot_h - 1
    box(frame, (1, fy2), (W - 2, foot_h - 1), TOK["footer"])
    box(frame, (1, fy2), (W - 2, 1), TOK["border"])
    bx = 16
    for label, wide in (("Fill mail: Coppergate (3)", 210), ("Settings", 90), ("Copy debug", 100)):
        box(frame, (bx, fy2 + 14), (wide, 28), TOK["panelAlt"])
        hairline_border(frame, (bx, fy2 + 14), (wide, 28), TOK["border"])
        text(d, (bx + wide / 2, fy2 + 28), label, 10, TOK["text"], anchor="mm")
        bx += wide + 10
    return frame


# ------------------------------------------------------ the settings window
def settings_window():
    W, H = 700, 600
    frame = Image.new("RGBA", (px(W), px(H)), (0, 0, 0, 0))
    box(frame, (0, 0), (W, H), TOK["bg"])
    hairline_border(frame, (0, 0), (W, H), TOK["border"])
    box(frame, (1, 1), (W - 2, 37), TOK["panel"])
    box(frame, (1, 1), (W - 2, 1), TOK["catch"])
    accent_rule(frame, (1, 38), W - 2, TOK["accentRule"])

    d = ImageDraw.Draw(frame)
    text(d, (W / 2, 19), "Quartermaster - Settings", 15, TOK["text"], bold=True, anchor="mm")
    cw, ch = 58, 16
    cx = W - 34 - cw
    box(frame, (cx, 11), (cw, ch), TOK["panelAlt"], 0.9)
    hairline_border(frame, (cx, 11), (cw, ch), TOK["rowLine"])
    text(d, (cx + cw / 2, 19), "v" + VERSION, 9, TOK["textMuted"], anchor="mm")
    text(d, (W - 22, 19), "X", 12, TOK["textMuted"], anchor="mm")

    text(d, (20, 46), "Click a box: the list shows toons you have used here (or type any name). Down/Up cycles, Tab or a click fills it, Enter saves, Esc cancels.",
         9, (0.7, 0.7, 0.7))

    # column divider
    box(frame, (400, 70), (1, 260), TOK["divider"])

    # WHO IS WHO
    text(d, (20, 82), "WHO IS WHO", 11, (0.95, 0.95, 0.97), bold=True)
    accent_rule(frame, (20, 98), 74, TOK["accentRule"])
    roles = ["Blacksmith", "Leatherworker", "Tailor", "Alchemist", "Enchanter", "Engineer", "Bank alt"]
    names = ["Brigid", "Zephyrine", "", "Demetrius", "", "", "Coppergate"]
    y = 96
    for role, name in zip(roles, names):
        text(d, (20, y + 11), role, 10, TOK["text"], anchor="lm")
        box(frame, (175, y), (160, 22), TOK["footer"])
        hairline_border(frame, (175, y), (160, 22), TOK["border"])
        if name:
            text(d, (183, y + 11), name, 10, TOK["text"], anchor="lm")
        y += 28

    # GOLD column
    gx = 420
    text(d, (gx, 82), "GOLD", 11, (0.95, 0.95, 0.97), bold=True)
    accent_rule(frame, (gx, 98), 44, TOK["accentRule"])
    text(d, (gx, 104), "each character's purse, richest first", 9, (0.55, 0.55, 0.55))
    ledger = [("Nocturne", "1,204g 12s 44c"), ("Coppergate", "312g 04s 11c"), ("Brigid", "48g 90s")]
    for i, (who, money) in enumerate(ledger):
        ry = 122 + i * 18
        if i % 2 == 1:
            box(frame, (gx, ry - 2), (W - gx - 20, 18), TOK["stripe"])
        text(d, (gx, ry + 6), who, 9, (0.95, 0.95, 0.97), anchor="lm")
        text(d, (W - 20, ry + 6), money, 9, (1.0, 0.82, 0.25), anchor="rm")
    text(d, (gx, 182), "total 1,565g 06s 55c across 3 toon(s)", 9, (0.7, 0.7, 0.7))
    text(d, (gx, 210), "keep on each toon", 9, (0.9, 0.9, 0.9))
    box(frame, (gx, 224), (100, 22), TOK["footer"])
    hairline_border(frame, (gx, 224), (100, 22), TOK["border"])
    text(d, (gx + 8, 235), "500", 10, TOK["text"], anchor="lm")
    text(d, (gx + 108, 235), "e.g. 500 / 5g 41s / 1c", 9, (0.55, 0.55, 0.55), anchor="lm")
    text(d, (gx, 262), "keep on this toon", 9, (0.9, 0.9, 0.9))
    box(frame, (gx, 276), (100, 22), TOK["footer"])
    hairline_border(frame, (gx, 276), (100, 22), TOK["border"])
    text(d, (gx + 8, 287), "1500", 10, TOK["text"], anchor="lm")
    text(d, (gx + 108, 287), "blank = the account amount", 9, (0.55, 0.55, 0.55), anchor="lm")
    text(d, (gx, 316), "you carry 1,204g 12s 44c - 704g 12s 44c over the keep", 9, (0.7, 0.7, 0.7))
    text(d, (gx, 330), "(this toon's amount), for Coppergate", 9, (0.7, 0.7, 0.7))
    text(d, (gx, 364), "nothing is sent until you press Send in the mailbox", 9, (0.45, 0.45, 0.45))

    # your toons chips
    text(d, (20, 320), "Your toons - click one to fill the role box you last clicked", 9, (0.55, 0.55, 0.55))
    chips = ["Brigid", "Zephyrine  (Leatherworker)", "Coppergate  (Bank alt)", "Demetrius", "Nocturne"]
    for i, c in enumerate(chips):
        cxp = 20 + (i % 2) * 192
        cyp = 336 + (i // 2) * 20
        text(d, (cxp, cyp), c, 9, TOK["textDim"])

    # footer band
    foot_h = 96
    fy = H - foot_h - 1
    box(frame, (1, fy), (W - 2, foot_h - 1), TOK["footer"])
    box(frame, (1, fy), (W - 2, 1), TOK["divider"])
    box(frame, (20, fy + 62), (150, 22), TOK["panelAlt"])
    hairline_border(frame, (20, fy + 62), (150, 22), TOK["border"])
    text(d, (95, fy + 73), "Clear classifications", 10, TOK["text"], anchor="mm")
    box(frame, (W - 170, fy + 62), (150, 22), TOK["panelAlt"])
    hairline_border(frame, (W - 170, fy + 62), (150, 22), TOK["border"])
    text(d, (W - 95, fy + 73), "Use this toon's skills", 10, TOK["text"], anchor="mm")
    box(frame, (W - 170, fy + 34), (150, 22), TOK["panelAlt"])
    hairline_border(frame, (W - 170, fy + 34), (150, 22), TOK["border"])
    text(d, (W - 95, fy + 45), "Copy debug", 10, TOK["text"], anchor="mm")
    text(d, (W / 2, H - 18), "Saved account wide - every toon reads the same list.", 9, (0.55, 0.55, 0.55), anchor="mm")
    return frame


def main():
    out = Path(sys.argv[1] if len(sys.argv) > 1 else "QM-013-preview.png")
    mw, sw = main_window(), settings_window()
    pad, top = 40, 60
    W = pad + 620 + pad + 700 + pad
    H = top + 600 + pad + 46
    img = game_backdrop(W, H)
    paste(img, mw, (pad, top + 20))
    paste(img, sw, (pad + 620 + pad, top))
    d = ImageDraw.Draw(img)
    text(d, (pad, 22), "Quartermaster 0.15.6 - Polestar Hairline tokens (mock rendered from UI/Skin.lua; not a client capture)",
         12, (235, 238, 242), bold=True)
    text(d, (pad, H - 26), "/qm 620x560 with a mailbox behind it", 10, (190, 195, 200))
    text(d, (pad + 660, H - 26), "/qms and /gold 700x600 - one settings page", 10, (190, 195, 200))
    img = img.resize((W, H), Image.LANCZOS)
    out.parent.mkdir(parents=True, exist_ok=True)
    img.save(out)
    print("wrote", out, img.size)


if __name__ == "__main__":
    main()
