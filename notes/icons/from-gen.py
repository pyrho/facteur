#!/usr/bin/env python3
"""Ship Krea's chosen badge: keep its letterform and plate, snap to the La Poste
palette, cut the white field to transparency, emit PNG previews + TGA textures.

Chooser: the 4th candidate (rounded-square yellow badge, black outline, F).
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


def main():
    w, h, rows = an.read_png(SRC)

    # 1. the plate: bbox of every yellow pixel
    xs, ys = [], []
    for y in range(h):
        r = rows[y]
        for x in range(w):
            i = x * 4
            if an.classify(r[i], r[i + 1], r[i + 2]) == "yellow":
                xs.append(x); ys.append(y)
    x0, x1, y0, y1 = min(xs), max(xs), min(ys), max(ys)
    print(f"plate bbox ({x0},{y0})-({x1},{y1})  {x1-x0+1}x{y1-y0+1}")

    # 2. rebuild: palette snap + transparency outside the plate.
    #    Rim vs letter is decided by CONNECTIVITY, not by distance: Krea's F is
    #    wider than the outline, so a geometric inset paints part of the letter
    #    black. The outline is the dark component that touches the plate border;
    #    the F is an island inside the field.
    W, H = x1 - x0 + 1, y1 - y0 + 1
    dark = bytearray(W * H)
    for y in range(y0, y1 + 1):
        src = rows[y]
        base = (y - y0) * W
        for x in range(x0, x1 + 1):
            i = x * 4
            if src[i] + src[i + 1] + src[i + 2] < 330:
                dark[base + (x - x0)] = 1

    seen = bytearray(W * H)
    rim_mask = bytearray(W * H)
    stack = []
    for x in range(W):                      # seed from the plate border
        for y in (0, H - 1):
            i = y * W + x
            if dark[i] and not seen[i]:
                seen[i] = 1; stack.append(i)
    for y in range(H):
        for x in (0, W - 1):
            i = y * W + x
            if dark[i] and not seen[i]:
                seen[i] = 1; stack.append(i)
    while stack:
        c = stack.pop()
        rim_mask[c] = 1
        cx, cy = c % W, c // W
        for nx, ny in ((cx + 1, cy), (cx - 1, cy), (cx, cy + 1), (cx, cy - 1)):
            if 0 <= nx < W and 0 <= ny < H:
                ni = ny * W + nx
                if dark[ni] and not seen[ni]:
                    seen[ni] = 1; stack.append(ni)
    rim_px = sum(rim_mask)

    # the letter = EVERY dark pixel that is not the border-connected rim.
    # Krea's glyph has detached serifs, so "largest island only" breaks the F
    # into blue fragments with black gaps at small sizes.
    letter_mask = bytearray(W * H)
    for idx in range(W * H):
        if dark[idx] and not rim_mask[idx]:
            letter_mask[idx] = 1
    letter_px = sum(letter_mask)
    print(f"rim {rim_px}px (border-connected), letter {letter_px}px (all other dark ink)")

    out = []
    for y in range(y0, y1 + 1):
        row = bytearray()
        src = rows[y]
        base = (y - y0) * W
        for x in range(x0, x1 + 1):
            i = x * 4
            k = base + (x - x0)
            if letter_mask[k]:
                row += bytes((*BLUE, 255))
            elif rim_mask[k]:
                row += bytes((*BLACK, 255))
            else:
                R, G, B = src[i], src[i + 1], src[i + 2]
                if R > 235 and G > 235 and B > 235:
                    # white: outside the badge (page) -> transparent; inside it
                    # (a hairline gap Krea left in the glyph) -> letter or field.
                    cx, cy = x - x0, y - y0
                    inside = True
                    for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                        hit = False
                        for step in range(1, 15):
                            nx, ny = cx + dx * step, cy + dy * step
                            if not (0 <= nx < W and 0 <= ny < H):
                                break
                            if dark[ny * W + nx] or an.classify(
                                    rows[y0 + ny][(x0 + nx) * 4], rows[y0 + ny][(x0 + nx) * 4 + 1],
                                    rows[y0 + ny][(x0 + nx) * 4 + 2]) == "yellow":
                                hit = True
                                break
                        if not hit:
                            inside = False
                            break
                    if not inside:
                        row += bytes((0, 0, 0, 0))
                    else:
                        near_letter = False
                        for dy in range(-4, 5):
                            for dx in range(-4, 5):
                                nx, ny = cx + dx, cy + dy
                                if 0 <= nx < W and 0 <= ny < H and letter_mask[ny * W + nx]:
                                    near_letter = True
                                    break
                            if near_letter:
                                break
                        row += bytes((*(BLUE if near_letter else YELLOW), 255))
                else:
                    # antialiased edge: nearest palette entry, never a hole
                    bestc, bestd = YELLOW, None
                    for cand in (YELLOW, BLUE, BLACK):
                        d = (R - cand[0]) ** 2 + (G - cand[1]) ** 2 + (B - cand[2]) ** 2
                        if bestd is None or d < bestd:
                            bestc, bestd = cand, d
                    row += bytes((*bestc, 255))
        out.append(bytes(row))
    print(f"painted {W}x{H}")

    def resample(src_rows, sw, sh, dw, dh):
        res = []
        for ty in range(dh):
            row = bytearray()
            for tx in range(dw):
                r_ = g_ = b_ = a_ = n_ = 0
                sx0, sy0 = tx * sw / dw, ty * sh / dh
                sx1, sy1 = (tx + 1) * sw / dw, (ty + 1) * sh / dh
                for sy in range(int(sy0), min(max(int(sy0) + 1, int(sy1 + 0.999)), sh)):
                    srow = src_rows[sy]
                    for sx in range(int(sx0), min(max(int(sx0) + 1, int(sx1 + 0.999)), sw)):
                        i = sx * 4
                        a = srow[i + 3]
                        r_ += srow[i] * a; g_ += srow[i + 1] * a; b_ += srow[i + 2] * a
                        a_ += a; n_ += 1
                if a_:
                    row += bytes((r_ // a_, g_ // a_, b_ // a_, a_ // (n_ or 1)))
                else:
                    row += bytes((0, 0, 0, 0))
            res.append(bytes(row))
        return res

    def write_tga(path, size, rr):
        header = struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, size, size, 32, 0x28)
        body = bytearray()
        for row in rr:
            for x in range(size):
                i = x * 4
                body += bytes((row[i + 2], row[i + 1], row[i], row[i + 3]))
        pathlib.Path(path).write_bytes(header + bytes(body))

    for size in (128, 64, 32):
        scaled = resample(out, W, H, size, size)
        bi.write_png(HERE / f"facteur-krea-F-{size}.png", size, size, scaled)
        print(f"wrote facteur-krea-F-{size}.png")
    write_tga(HERE / "FacteurIcon64.tga", 64, resample(out, W, H, 64, 64))
    write_tga(HERE / "FacteurIcon32.tga", 32, resample(out, W, H, 32, 32))
    print("wrote FacteurIcon64.tga / FacteurIcon32.tga")


if __name__ == "__main__":
    main()
