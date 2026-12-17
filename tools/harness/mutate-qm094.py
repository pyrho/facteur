#!/usr/bin/env python3
"""mutate-qm094.py -- prove the AH helper panel, once around the loop.

QM-094, UI/Auction.lua: a panel beside Blizzard's AuctionHouseFrame that lists the
auction pile, picks a stack up on drag (never posts), and recategorizes from the
panel (right-click = keep, chip = next verdict).

  MA  show-at-login               -> the boot frame opens the panel at load
  MB  every-row                   -> Collect() drops the verdict == "auction" filter
  MC  right-click-writes-nothing  -> KeepRow returns before ApplyVerdict
  MD  drag-uses-UseContainerItem  -> the drag calls the vendor's sell call
  ME  places-over-the-AH-frame    -> fits() says yes to every side

Run:  python tools/harness/mutate-qm094.py
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern was gone.
Exit 0 only when every mutant is CAUGHT (caught == 5, survived == 0, invalid == 0).

-- anchors: UI/Auction.lua: Panel.Collect, KeepRow, PickupContainerItem, fits, boot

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
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm094")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

AUCTION = "UI/Auction.lua"
SUITE = "ahpanel.lua"

# The exact lines each mutant replaces. apply() refuses unless the old text occurs
# exactly once, so a rewrite that moves the code reads INVALID, never a silent pass.
BOOT = 'local boot = CreateFrame("Frame")\n'

FILTER = ('        if e and r.verdict == "auction" and not r.questItem and e.itemID\n'
          '            and not SetItem(e.itemID) then\n')

KEEP = '    return Recategorize(row, itemID, "keep", nil)\n'

PICKUP = '    local ok, err = ns.PCall({ "C_Container.PickupContainerItem" }, bag, slot)\n'

# QM-139 moved the side choice out of a local fits() into Decide(wantW): the RIGHT side is taken when its room
# covers the wanted width. The mutant makes that test always true (every side "fits" -> never flips LEFT).
FITS = '    if right >= wantW then return { side = "RIGHT", width = wantW, spot = "ah", ah = ah } end\n'

G_LOGIN = "[1] nothing is built at login (no FacteurAuctionPanel before the event)"
G_ROWS = "[2] rows are exactly the verdict-auction rows, in bag order"
G_KEEP = "[3] the right-click wrote the keep override"
G_DRAG = "[5] OnDragStart calls PickupContainerItem exactly once"
G_SIDE = "[6] near the right edge the panel flips to the LEFT side"

# (tag, [(file, old, new), ...], [(suite, needle-that-must-appear-in-a-FAIL), ...])
MUTANTS = [
    ("MA-show-at-login", [
        (AUCTION, BOOT,
         BOOT + 'Panel:Open()   -- MUTANT MA: the panel is built and shown at load\n'),
    ], [(SUITE, G_LOGIN)]),
    ("MB-every-row", [
        (AUCTION, FILTER,
         '        if e and not r.questItem and e.itemID and not SetItem(e.itemID) then   -- MUTANT MB: no verdict filter\n'),
    ], [(SUITE, G_ROWS)]),
    ("MC-right-click-writes-nothing", [
        (AUCTION, KEEP,
         '    if true then return true end   -- MUTANT MC: returns before ApplyVerdict\n' + KEEP),
    ], [(SUITE, G_KEEP)]),
    ("MD-drag-uses-UseContainerItem", [
        (AUCTION, PICKUP,
         '    local ok, err = ns.PCall({ "C_Container.UseContainerItem" }, bag, slot)   -- MUTANT MD\n'),
    ], [(SUITE, G_DRAG)]),
    ("ME-places-over-the-AH-frame", [
        (AUCTION, FITS,
         '    if true then return { side = "RIGHT", width = wantW, spot = "ah", ah = ah } end   -- MUTANT ME: every side "fits"\n'),
    ], [(SUITE, G_SIDE)]),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


def apply(root, rel, old, new):
    path = os.path.join(root, rel)
    with open(path, encoding="utf-8") as fh:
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
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = 0
    for tag, edits, guards in MUTANTS:
        root = fresh_copy(tag)
        applied = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("INVALID  %-34s pattern gone from %s" % (tag, rel))
                applied = False
                break
        if not applied:
            invalid += 1
            continue
        for suite, needle in guards:
            out = run_node(root, suite)
            lines = out.splitlines()
            passes = [l for l in lines if l.startswith("PASS")]
            fails = [l for l in lines if l.startswith("FAIL")]
            run_error = [l for l in lines
                         if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
            named = [l for l in fails if needle in l]
            if not passes and not fails:
                print("INVALID  %-34s %-12s suite did not run" % (tag, suite))
                for l in run_error[:1]:
                    print("         " + l[:170])
                invalid += 1
            elif named:
                print("CAUGHT   %-34s %-12s %d PASS / %d FAIL -- %s"
                      % (tag, suite, len(passes), len(fails), named[0][:110]))
                caught += 1
            else:
                print("SURVIVED %-34s %-12s %d PASS / %d FAIL (no FAIL naming %r)"
                      % (tag, suite, len(passes), len(fails), needle))
                if fails:
                    print("         " + fails[0][:170])
                survived += 1
    total = len(MUTANTS)
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (caught == total and survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
