#!/usr/bin/env python3
"""mutate-qm139.py -- prove the AH panel's width follows its text (variable, capped).

QM-139, UI/Auction.lua: the panel measures every row's FULL text with the row's
own FontStrings, settles on clamp(need, PANEL_MIN, min(560, 30% of the screen)),
cuts what does not fit with a three-dot ellipsis (the row's hover keeps the whole
sentence), and places the panel with the LIVE width before laying the rows out.
The guards are ahpanel.lua's block [11]. Every mutant is ONE literal replacement
in a copy of src; the suite must print a real `FAIL  <check name>` line naming
the check below (a LOAD/RUN error is INVALID, never a catch).

  MA  the width stays hard-coded at PANEL_MIN (the old 300 slab)
  MB  only the rows inside the viewport are measured
  MC  the cap is removed (the panel grows past 560 / past 30% of the screen)
  MD  the ellipsis is dropped: an over-long line is drawn in full
  ME  the placement still treats PANEL_MIN as the wanted width
  MF  the row's hover shows the CLIPPED text instead of the full sentence
  MG  the floor is dropped (a short panel shrinks below PANEL_MIN)

Run:  python tools/harness/mutate-qm139.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED (invalid > 0), never a skip.

-- anchors: UI/Auction.lua: Panel.Draw
-- anchors: UI/Auction.lua: FitText, FitName
-- anchors: UI/Auction.lua: Decide
-- anchors: UI/Auction.lua: RowNeed
-- anchors: UI/Auction.lua: Lay

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
mutguard.guard_out() (tools/harness/mutguard.py) enforces that here, and
tools/harness/test-mutguard.py proves it for every registered runner.
"""
import os
import shutil
import subprocess
import sys

import mutguard   # QM-253: a mutant run must reach its suite's end line to count

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm139"), "qm139")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

AUCTION = "UI/Auction.lua"
SUITE = "ahpanel.lua"

# The literals. Each must occur exactly once in its file.
WIDTH = "    panelW = dec and dec.width or wanted\n"
NEED = ("        local rn = RowNeed(row)\n"
        "        if rn > need then need = rn end\n")
NEED_MUT = ("        local rn = RowNeed(row)\n"
            "        if i <= math.floor(LIST_MAX / ROW_H) and rn > need then need = rn end"
            "   -- MUTANT MB: the rows inside the viewport only\n")
CLAMP = "    if wanted < PANEL_MIN then wanted = PANEL_MIN elseif wanted > capW then wanted = capW end\n"
ELLIPSIS = "    fs:SetText(name:sub(1, best) .. ELLIPSIS .. count)\n"
SIDES = ("    if right >= wantW then return { side = \"RIGHT\", width = wantW, spot = \"ah\", ah = ah } end\n"
         "    if left >= wantW then return { side = \"LEFT\", width = wantW, spot = \"ah\", ah = ah } end\n")
HOVER = "                GameTooltip:AddLine(tostring(cut[i]), ns.Shade(C.textDim), true)\n"

G_WIDE = "[11] (b) a longer name widens the panel to exactly its need"
G_LAST = "[11] (h) a long line on the LAST row still widens the panel"
G_CAP = "[11] (c) text past the cap holds the width at PANEL_MAX"
G_DOTS = "[11] (c) ...the drawn line ends in three dots"
G_SHRINK = "[11] (e) neither side takes it: shrink to the free space on the roomier side"
G_FULL = "[11] (c) ...and the row's hover carries the FULL sentence"
G_MIN = "[11] (a) short text stays at PANEL_MIN"

# (tag, [(file, old, new), ...], needle that must appear in an ahpanel FAIL line)
MUTANTS = [
    ("MA", "the width stays hard-coded at PANEL_MIN (the old 300 slab)", [
        (AUCTION, WIDTH,
         "    panelW = PANEL_MIN   -- MUTANT MA: the fixed slab, the defect\n"),
    ], G_WIDE),
    ("MB", "only the rows inside the viewport are measured", [
        (AUCTION, NEED, NEED_MUT),
    ], G_LAST),
    ("MC", "the cap is removed (the panel grows past 560)", [
        (AUCTION, CLAMP,
         "    if wanted < PANEL_MIN then wanted = PANEL_MIN end   -- MUTANT MC: no cap\n"),
    ], G_CAP),
    ("MD", "the ellipsis is dropped: an over-long line is drawn in full", [
        (AUCTION, ELLIPSIS,
         "    fs:SetText(name .. count)   -- MUTANT MD: no three dots, the text overdraws\n"),
    ], G_DOTS),
    ("ME", "the placement still treats PANEL_MIN as the wanted width", [
        (AUCTION, SIDES,
         "    if right >= PANEL_MIN then return { side = \"RIGHT\", width = wantW, spot = \"ah\", ah = ah } end\n"
         "    if left >= PANEL_MIN then return { side = \"LEFT\", width = wantW, spot = \"ah\", ah = ah } end   -- MUTANT ME\n"),
    ], G_SHRINK),
    ("MF", "the row's hover shows the CLIPPED text, not the full sentence", [
        (AUCTION, HOVER,
         "                GameTooltip:AddLine(tostring(self.label and self.label:GetText() or \"\"),"
         " ns.Shade(C.textDim), true)   -- MUTANT MF\n"),
    ], G_FULL),
    ("MG", "the floor is dropped (a short panel shrinks below PANEL_MIN)", [
        (AUCTION, CLAMP,
         "    if wanted > capW then wanted = capW end   -- MUTANT MG: no floor\n"),
    ], G_MIN),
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
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = total = 0
    for tag, what, edits, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        applied = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once" % (tag, old[:60], rel))
                applied = False
                break
        if not applied:
            invalid += 1
            continue
        out = run_node(root, SUITE)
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
