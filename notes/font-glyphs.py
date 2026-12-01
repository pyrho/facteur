#!/usr/bin/env python3
"""Per-glyph vertical metrics for the characters that actually get clipped.

head.yMin/yMax cover every glyph in the font (symbols, accents), so comparing
them to the line box proves nothing. This walks cmap -> loca -> glyf and reports
the real bbox of each requested character.
"""
import struct, sys, pathlib

TEXT = "FILRESHgpy"


def tables(d):
    n = struct.unpack(">H", d[4:6])[0]
    out = {}
    for i in range(n):
        off = 12 + i * 16
        tag = d[off:off + 4].decode("latin-1")
        o, l = struct.unpack(">II", d[off + 8:off + 16])
        out[tag] = (o, l)
    return out


def cmap_map(d, base):
    n = struct.unpack(">H", d[base + 2:base + 4])[0]
    best = None
    for i in range(n):
        o = base + 4 + i * 8
        pid, eid, off = struct.unpack(">HHI", d[o:o + 8])
        if (pid, eid) in ((3, 1), (3, 10), (0, 3), (0, 4)):
            sub = base + off
            fmt = struct.unpack(">H", d[sub:sub + 2])[0]
            if fmt == 4:
                best = sub
                break
    if not best:
        return {}
    sub = best
    segX2 = struct.unpack(">H", d[sub + 6:sub + 8])[0]
    seg = segX2 // 2
    ends = struct.unpack(">%dH" % seg, d[sub + 14:sub + 14 + segX2])
    starts_off = sub + 14 + segX2 + 2
    starts = struct.unpack(">%dH" % seg, d[starts_off:starts_off + segX2])
    deltas_off = starts_off + segX2
    deltas = struct.unpack(">%dh" % seg, d[deltas_off:deltas_off + segX2])
    range_off = deltas_off + segX2
    ranges = struct.unpack(">%dH" % seg, d[range_off:range_off + segX2])
    m = {}
    for cp in (ord(c) for c in TEXT):
        for i in range(seg):
            if starts[i] <= cp <= ends[i]:
                if ranges[i] == 0:
                    g = (cp + deltas[i]) & 0xFFFF
                else:
                    gi = range_off + i * 2 + ranges[i] + (cp - starts[i]) * 2
                    g = struct.unpack(">H", d[gi:gi + 2])[0]
                    if g:
                        g = (g + deltas[i]) & 0xFFFF
                m[cp] = g
                break
    return m


def report(path):
    d = pathlib.Path(path).read_bytes()
    t = tables(d)
    upem = struct.unpack(">H", d[t["head"][0] + 18:t["head"][0] + 20])[0]
    longloca = struct.unpack(">h", d[t["head"][0] + 50:t["head"][0] + 52])[0] == 1
    h = t["hhea"][0]
    asc, desc = struct.unpack(">hh", d[h + 4:h + 8])
    loca, glyf, cmap = t["loca"][0], t["glyf"][0], t["cmap"][0]
    m = cmap_map(d, cmap)

    def gid_off(g):
        if longloca:
            o = struct.unpack(">I", d[loca + g * 4:loca + g * 4 + 4])[0]
        else:
            o = struct.unpack(">H", d[loca + g * 2:loca + g * 2 + 2])[0] * 2
        return glyf + o

    print(f"\n{pathlib.Path(path).name}  upem={upem}  hhea asc={asc} desc={desc}")
    worst_lo, worst_hi = 0, 0
    for ch in TEXT:
        g = m.get(ord(ch))
        if not g:
            continue
        o = gid_off(g)
        ncont = struct.unpack(">h", d[o:o + 2])[0]
        if ncont == 0:
            continue
        xmin, ymin, xmax, ymax = struct.unpack(">hhhh", d[o + 2:o + 10])
        worst_lo = min(worst_lo, ymin)
        worst_hi = max(worst_hi, ymax)
        flag = ""
        if ymin < desc:
            flag += "  <-- below descender"
        if ymax > asc:
            flag += "  <-- above ascender"
        print(f"   '{ch}' gid={g:4d}  yMin={ymin:5d} yMax={ymax:5d}  ({(ymin)/upem:+.3f}..{(ymax)/upem:+.3f} em){flag}")
    print(f"   worst ink span {worst_lo/upem:+.3f}..{worst_hi/upem:+.3f} em   "
          f"line box {(-desc)/upem:.3f}..{asc/upem:.3f} em")
    print(f"   -> real letters {'EXCEED' if (worst_lo < desc or worst_hi > asc) else 'FIT'} the metrics")


for p in sys.argv[1:]:
    report(p)
