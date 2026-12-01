#!/usr/bin/env python3
"""Build the Facteur icon from the La Poste reference: extract the real bird,
composite it on a postal plate, emit PNGs (and later TGAs).

Pure stdlib: PNG decode/encode via zlib + struct. No PIL on this box.
"""
import struct, zlib, sys, pathlib

HERE = pathlib.Path(__file__).parent
REF  = HERE / "laposte-ref.png"

YELLOW = (255, 204, 0)
BLUE   = (0, 35, 149)
BLACK  = (11, 11, 11)


def read_png(path):
    d = pathlib.Path(path).read_bytes()
    assert d[:8] == b"\x89PNG\r\n\x1a\n", "not a png"
    pos, chunks = 8, {}
    order = []
    while pos < len(d):
        ln = struct.unpack(">I", d[pos:pos + 4])[0]
        typ = d[pos + 4:pos + 8].decode()
        chunks.setdefault(typ, b"")
        chunks[typ] += d[pos + 8:pos + 8 + ln]
        order.append(typ)
        pos += 12 + ln
        if typ == "IEND":
            break
    w, h, bd, ct, comp, filt, inter = struct.unpack(">IIBBBBB", chunks["IHDR"][:13])
    assert bd == 8 and ct == 6 and inter == 0, (bd, ct, inter)
    raw = zlib.decompress(chunks["IDAT"])
    bpp, stride = 4, w * 4
    out, prev = [], bytearray(stride)
    p = 0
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
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[i] = (line[i] + pr) & 0xFF
        out.append(bytes(line))
        prev = line
    return w, h, out


def write_png(path, w, h, rows):
    def chunk(t, data):
        return struct.pack(">I", len(data)) + t + data + struct.pack(">I", zlib.crc32(t + data) & 0xFFFFFFFF)
    raw = b"".join(b"\x00" + r for r in rows)
    png = b"\x89PNG\r\n\x1a\n"
    png += chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
    png += chunk(b"IDAT", zlib.compress(raw, 9))
    png += chunk(b"IEND", b"")
    pathlib.Path(path).write_bytes(png)


def mask_bbox(w, h, rows, pred):
    x0, y0, x1, y1, n = w, h, -1, -1, 0
    for y in range(h):
        r = rows[y]
        for x in range(w):
            i = x * 4
            if pred(r[i], r[i + 1], r[i + 2], r[i + 3]):
                n += 1
                if x < x0: x0 = x
                if x > x1: x1 = x
                if y < y0: y0 = y
                if y > y1: y1 = y
    return x0, y0, x1, y1, n


def is_blue(r, g, b, a):
    return a > 128 and b > 90 and r < 90 and g < 90


def is_yellow(r, g, b, a):
    return a > 128 and r > 200 and g > 150 and b < 130


def bilinear(rows, w, h, fx, fy):
    """RGBA at fractional source coords, clamped."""
    x0, y0 = int(fx), int(fy)
    x1, y1 = min(x0 + 1, w - 1), min(y0 + 1, h - 1)
    dx, dy = fx - x0, fy - y0
    out = []
    for c in range(4):
        p00, p10 = rows[y0][x0 * 4 + c], rows[y0][x1 * 4 + c]
        p01, p11 = rows[y1][x0 * 4 + c], rows[y1][x1 * 4 + c]
        top = p00 + (p10 - p00) * dx
        bot = p01 + (p11 - p01) * dx
        out.append(int(top + (bot - top) * dy + 0.5))
    return out


def rounded_plate(size, radius, rim):
    """Yellow rounded square with a black rim, as an RGBA row list."""
    rows = []
    for y in range(size):
        row = bytearray()
        for x in range(size):
            # signed distance to the rounded rect boundary
            cx = min(max(x + 0.5, radius), size - radius)
            cy = min(max(y + 0.5, radius), size - radius)
            dx, dy = (x + 0.5) - cx, (y + 0.5) - cy
            dist = (dx * dx + dy * dy) ** 0.5
            edge = dist - radius            # >0 outside the plate
            if edge > 0:
                row += bytes((0, 0, 0, 0))
            elif edge > -rim:
                row += bytes((*BLACK, 255))
            else:
                row += bytes((*YELLOW, 255))
        rows.append(bytes(row))
    return rows


def compose(size, bird_rows, bw, bh, box, radius, rim, target_frac, offset):
    plate = rounded_plate(size, radius, rim)
    # scale bird so its width is target_frac of the plate
    scale = (size * target_frac) / bw
    dw, dh = max(1, int(bw * scale)), max(1, int(bh * scale))
    ox = int((size - dw) / 2) + offset[0]
    oy = int((size - dh) / 2) + offset[1]
    rows = [bytearray(r) for r in plate]
    for ty in range(dh):
        sy = box[1] + ty / scale
        for tx in range(dw):
            sx = box[0] + tx / scale
            r, g, b, a = bilinear(bird_rows, 1 << 30, 1 << 30, sx, sy) if False else (0, 0, 0, 0)
            rows_ = None
    return rows


def blue_columns(w, h, rows):
    """Column histogram of blue pixels, to split the wordmark from the bird."""
    cols = [0] * w
    for y in range(h):
        r = rows[y]
        for x in range(w):
            i = x * 4
            if is_blue(r[i], r[i + 1], r[i + 2], r[i + 3]):
                cols[x] += 1
    return cols


def last_cluster(cols, gap):
    """Bbox columns of the rightmost blue cluster, separated by >= gap empty columns."""
    end = None
    for x in range(len(cols) - 1, -1, -1):
        if cols[x]:
            end = x
            break
    if end is None:
        return None
    start, empty = end, 0
    while start > 0:
        if cols[start - 1] == 0:
            empty += 1
            if empty >= gap:
                break
        else:
            empty = 0
        start -= 1
    return start + empty, end


def crop(rows, w, box):
    """RGBA rows for a bbox (x0, y0, x1, y1)."""
    x0, y0, x1, y1 = box
    out = []
    for y in range(y0, y1 + 1):
        out.append(rows[y][x0 * 4:(x1 + 1) * 4])
    return out


def write_crop(path, rows, box, target_h):
    x0, y0, x1, y1 = box
    cw, ch = x1 - x0 + 1, y1 - y0 + 1
    scale = target_h / ch
    ow, oh = max(1, int(cw * scale)), target_h
    # crop the ACTUAL box: slice each row at the box's x offset, keep box's y range
    src = [rows[y][x0 * 4:(x1 + 1) * 4] for y in range(y0, y1 + 1)]
    out_rows = []
    for ty in range(oh):
        row = bytearray()
        sy = ty / scale
        for tx in range(ow):
            r, g, b, a = bilinear(src, cw, ch, tx / scale, sy)
            row += bytes((r, g, b, a))
        out_rows.append(bytes(row))
    write_png(path, ow, oh, out_rows)
    return ow, oh


def main():
    w, h, rows = read_png(REF)
    bx0, by0, bx1, by1, blue_n = mask_bbox(w, h, rows, is_blue)
    yx0, yy0, yx1, yy1, yellow_n = mask_bbox(w, h, rows, is_yellow)
    print(f"reference {w}x{h}")
    print(f"blue pixels  {blue_n:8d}  bbox=({bx0},{by0})-({bx1},{by1})  size={bx1-bx0+1}x{by1-by0+1}")
    print(f"yellow pixels{yellow_n:8d}  bbox=({yx0},{yy0})-({yx1},{yy1})  size={yx1-yx0+1}x{yy1-yy0+1}")
    assert yx0 <= bx0 and bx1 <= yx1 and yy0 <= by0 and by1 <= yy1, "bird outside the plate?"

    cols = blue_columns(w, h, rows)
    cluster = last_cluster(cols, gap=24)
    assert cluster, "no blue cluster found"
    cx0, cx1 = cluster
    # vertical bbox of just that cluster
    ty0, ty1 = h, -1
    for y in range(h):
        r = rows[y]
        for x in range(cx0, cx1 + 1):
            i = x * 4
            if is_blue(r[i], r[i + 1], r[i + 2], r[i + 3]):
                ty0 = min(ty0, y); ty1 = max(ty1, y)
    bird = (cx0, ty0, cx1, ty1)
    print(f"rightmost blue cluster (the bird): x {cx0}-{cx1}, y {ty0}-{ty1}  size={cx1-cx0+1}x{ty1-ty0+1}")
    ow, oh = write_crop(HERE / "bird-crop.png", rows, bird, 320)
    print(f"wrote bird-crop.png  {ow}x{oh}")
    (HERE / "bird-bbox.txt").write_text(",".join(map(str, bird)))


if __name__ == "__main__":
    main()

