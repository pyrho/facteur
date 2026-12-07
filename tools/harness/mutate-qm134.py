#!/usr/bin/env python3
"""mutate-qm134.py -- prove the AH panel's market view (the strip and the third line).

QM-134 draws, per AH row with a recorded scan: up to 7 bars on the name line,
oldest left / newest right, height = that scan's min scaled across the window's
own min..max; and a third muted line of numbers. Every mutant is ONE literal
replacement in a copy of src; tools/harness/ahpanel.lua must print a real
`FAIL  <check name>` line naming the check below (a LOAD/RUN error is INVALID).

  MA  the bars are drawn newest-LEFT (the window is reversed on screen)
  MB  the scale uses 0 as its floor instead of the window's min
  MC  the flat-series path divides by zero (hi - lo) instead of halving
  MD  the `stale N h` suffix is dropped past 24 h
  ME  the third line is written on a row with NO scan
  MF  the panelmarket switch is ignored (the panel draws with it OFF)
  MG  the third line's row height is the literal 11 instead of the shim's line
  MI  the scan's commit never redraws the open panel (the 6 s settle arm dropped)
  MJ  the scan's rising edge never redraws the panel (QM-152's marker draw gone)

Run:  python tools/harness/mutate-qm134.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED (the sweep fails on
           invalid > 0), never a skip.
-- anchors: UI/Auction.lua: LayoutRow
-- anchors: UI/Auction.lua: BarH
-- anchors: UI/Auction.lua: MarketLine
-- anchors: UI/Auction.lua: MarketOf
-- anchors: UI/Auction.lua: MarketOn
-- anchors: UI/Auction.lua: Panel.Draw
-- anchors: UI/Auction.lua: ArmScanRefresh, SyncScan
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm134"), "qm134")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

AUCTION = "UI/Auction.lua"

# The literals. Each must occur exactly once in its file.
# QM-154 split the bar's anchor across two lines (the strip now draws a bar +
# a dash + a riser per column), so MA anchors on the coordinate line itself --
# the dot's line carries a `(y - LINE_H)` tail and the riser's a `+ BAR_W`, so
# this one is unique.
BAR_X = '                        (i - 1) * (BAR_W + BAR_GAP) * px, 0)'
STEP = "    local step = (tonumber(v) or lo) - lo"
FLAT = "    if not lo or not hi or hi <= lo then return BAR_MAX / 2 end"
STALE = '        return text .. (" - stale %d h"):format(math.floor(age / 3600))'
NO_DATA = '            rawset(row, "__markettext", nil)\n            row.market:SetText("")'
NO_DATA_MUT = ('            rawset(row, "__markettext", nil)\n'
               '            row.market:SetText("min - - 0 in 0 lots - 1 scan")')
HIDE_MARKET = "        row.strip:Hide()\n        row.market:Hide()"
HIDE_MARKET_MUT = "        row.strip:Hide()\n        row.market:Show()   -- MUTANT ME"
GATE = "    return flags.panelmarket ~= false"
GATE_MUT = "    return true   -- MUTANT MF: the panelmarket switch is ignored"
LINE_H = "    if mk then rowH = rowH + hintBox + lineGap end"
WINDOW = "    for i = math.max(1, n - BAR_BARS + 1), n do"

# (tag, what, old, new, needle that must appear in an ahpanel FAIL line)
MUTANTS = [
    ("MA", "the bars are drawn newest-LEFT (the window reversed on screen)", BAR_X,
     '                        (n - i) * (BAR_W + BAR_GAP) * px, 0)',
     "[10] (a) ...bar i sits (i-1) * 4 px right of the strip's left edge"),
    ("MB", "the scale uses 0 as its floor, not the window's min", STEP,
     "    local step = (tonumber(v) or lo) - 0",
     "[10] (b) ...and the volume bars keep their own scale (1,1,1,12)"),
    ("MC", "a flat series divides by (hi - lo) and divides by zero", FLAT,
     "    if not lo or not hi or hi <= lo then return BAR_MAX / 2 / (hi - lo) end",
     "[10] (b) a flat window draws flat HALF-height points and bars"),
    ("MD", "the `stale N h` suffix is dropped past 24 h", STALE,
     "        return text",
     "[10] (c) past 24 h the trend is replaced by `stale N h`"),
    ("ME", "the third line is drawn on a row with NO scan", [
        (AUCTION, NO_DATA, NO_DATA_MUT),
        (AUCTION, HIDE_MARKET, HIDE_MARKET_MUT),
    ], "[10] (d) the item with no scan has no strip and no third line"),
    ("MF", "the panelmarket switch is ignored: the panel draws with it OFF", GATE,
     GATE_MUT,
     "[10] (h) the OFF switch draws the pre-market panel"),
    ("MG", "the third line's row height is the literal 11, not the shim's line", LINE_H,
     "    if mk then rowH = rowH + 11 end",
     "[10] (e) the row WITH the line is RowBox + one hint line"),
    ("MH", "the strip plots the OLDEST 7 scans instead of the newest 7", WINDOW,
     "    for i = 1, math.min(n, BAR_BARS) do",
     "[10] (a) ...the price LINE climbs oldest-left on its own median scale"),
    # QM-163: QM-152 added a SECOND redraw on the scan's rising edge (SyncScan),
    # so a scan now paints the open panel twice: once when the list starts
    # moving (old numbers, marker on) and once 6 s later, after the commit. MI
    # drops the settle arm; MJ drops the rising-edge draw. The suite's (m) block
    # plants the commit AFTER the event precisely so the two are separable.
    ("MI", "the scan's commit never redraws the open panel (settle arm dropped)",
     "    if event == \"REPLICATE_ITEM_LIST_UPDATE\" then\n        return ArmScanRefresh()",
     "    if event == \"REPLICATE_ITEM_LIST_UPDATE\" then\n        return nil",
     "[10] (m) a scan that lands while the panel is open redraws it once"),
    ("MJ", "the scan's rising edge never redraws the panel",
     "    if rose and frame and frame:IsShown() and type(Panel.Draw) == \"function\" then\n"
     "        Panel.Draw()\n"
     "    end",
     "    if false then\n"
     "        Panel.Draw()\n"
     "    end",
     "[10] (m) the scan's rising edge draws the open panel before the commit"),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


def apply(root, rel, old, new):
    """Replace `old` by `new` ONCE; False when `old` is not there exactly once."""
    path = os.path.join(root, rel)
    with open(path, encoding="utf-8", newline="") as fh:
        text = fh.read()
    if text.count(old) != 1:
        return False
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(text.replace(old, new, 1))
    return True


def run_node(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/" + suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=900,
    )
    return proc.stdout + proc.stderr


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = total = 0
    for tag, what, *rest in MUTANTS:
        needle = rest[-1]
        ctx = rest[:-1]
        # Both shapes: (what, old, new, needle) and (what, [(file, old, new), ...], needle).
        edits = [(AUCTION, ctx[0], ctx[1])] if len(ctx) == 2 else ctx[0]
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        ok = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once" % (tag, old[:60], rel))
                ok = False
                break
        if not ok:
            invalid += 1
            continue
        out = run_node(root, "ahpanel.lua")
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines
                     if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
        named = [l for l in fails if needle in l]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in run_error[:1]:
                print("         " + l[:170])
            invalid += 1
        elif named:
            print("CAUGHT   %-3s %s\n         %d PASS / %d FAIL -- %s"
                  % (tag, what, len(passes), len(fails), named[0][:140]))
            caught += 1
        else:
            print("SURVIVED %-3s %s\n         %d PASS / %d FAIL (no FAIL naming %r)"
                  % (tag, what, len(passes), len(fails), needle))
            if fails:
                print("         " + fails[0][:170])
            survived += 1
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
