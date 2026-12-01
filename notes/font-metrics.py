import struct, sys, pathlib

def tables(d):
    n = struct.unpack(">H", d[4:6])[0]
    out = {}
    for i in range(n):
        off = 12 + i*16
        tag = d[off:off+4].decode("latin-1")
        o, l = struct.unpack(">II", d[off+8:off+16])
        out[tag] = (o, l)
    return out

def report(path):
    d = pathlib.Path(path).read_bytes()
    t = tables(d)
    upem = struct.unpack(">H", d[t["head"][0]+18:t["head"][0]+20])[0]
    ymin, ymax = struct.unpack(">hh", d[t["head"][0]+38:t["head"][0]+42])
    h = t["hhea"][0]
    asc, desc, gap = struct.unpack(">hhh", d[h+4:h+10])
    name = pathlib.Path(path).name
    line = (asc - desc + gap) / upem
    ink = (ymax - ymin) / upem
    print(f"{name}: upem={upem} hhea asc={asc} desc={desc} gap={gap}")
    print(f"   line box  = {line:.3f} em   ink bbox = {ink:.3f} em  (yMin={ymin} yMax={ymax})")
    if "OS/2" in t:
        o = t["OS/2"][0]
        winA, winD = struct.unpack(">HH", d[o+74:o+78])
        typoA, typoD, typoG = struct.unpack(">hhh", d[o+68:o+74])
        print(f"   OS/2 winAscent={winA} winDescent={winD} typoAsc={typoA} typoDesc={typoD} typoGap={typoG}")
        print(f"   win line  = {(winA + winD)/upem:.3f} em")
    over = ink - line
    print(f"   -> ink exceeds the hhea line box by {over:+.3f} em "
          f"({'CLIPS glyphs' if over > 0.02 else 'fits'})")
    return over

for p in sys.argv[1:]:
    report(p)
