#!/usr/bin/env python3
"""mutate-qm166.py -- prove the AH panel's market view does NOT depend on the recorder.

0.29.25 shipped the pile rows without their trend strips. The cause was a GATE,
not a draw bug: `MarketOn()` read `flags.recorder == true and ...`, so recording
OFF (QM-162's CPU workaround: do not read the AH list) blanked a panel whose
stored scans were intact. QM-166 decouples the two -- the view reads the STORED
scans, the recorder flag gates recording -- and each mutant below puts one half
of that back where the suites can see it.

Every mutant is ONE literal replacement in a copy of src; tools/harness/ahpanel.lua
must print a real `FAIL  <check name>` line naming the check below (a LOAD/RUN
error is INVALID).

  MA  the recorder gate is back: an item with STORED scans keeps its strip hidden
  MB  the bars draw the PRICE instead of the volume (one scale for both units)
  MC  the scanning empty-state shell is gone (a recordless row draws nothing)
  MD  a row with no record SHOWS an empty strip (the click-eating zero-width bar)

Run:  python tools/harness/mutate-qm166.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED (the sweep fails on
           invalid > 0), never a skip.
-- anchors: UI/Auction.lua: MarketOn
-- anchors: UI/Auction.lua: LayoutRow
-- anchors: UI/Auction.lua: Panel.Draw
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm166"), "qm166")
NODE = os.environ.get("QM_NODE") or ("C:/Users/black/AppData/Local/hermes/tools/"
    "node-26.12.1-win32-x64/node.exe" if os.name == "nt" else "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", REPO + "/node_modules")

AUCTION = "UI/Auction.lua"

# The literals. Each must occur exactly once in its file.
GATE = "    return flags.panelmarket ~= false"
BAR_SRC = "            local v = rec and Sample(rec.units)"
SHELL = ("        elseif scanning then\n"
         "            -- QM-152: a record with no entry for this item is not a number.")
SHELL_MUT = ("        elseif false then\n"
             "            -- QM-152: a record with no entry for this item is not a number.")
SHOW_STRIP = "        if #mk.shown > 0 then row.strip:Show() else row.strip:Hide() end"
ELSE_HIDE = "        row.strip:Hide()\n        row.market:Hide()"
ELSE_HIDE_MUT = "        row.strip:Show()   -- MUTANT ME\n        row.market:Hide()"

# (tag, what, old, new, needle that must appear in an ahpanel FAIL line)
MUTANTS = [
    ("MA", "the recorder gate is back: an item with STORED scans keeps its strip hidden", GATE,
     "    return flags.panelmarket ~= false and flags.recorder == true",
     "[10] (h) QM-166 recording OFF: a row with stored scans still DRAWS its strip"),
    ("MB", "the bars draw the PRICE instead of the volume (one scale for both units)", BAR_SRC,
     "            local v = rec and Sample(rec.median)",
     "[10] (a) ...bars follow the VOLUME window (falling 12,7,1) while the line rises 1,7,12"),
    ("MC", "the scanning empty-state shell is gone: a recordless row draws nothing", SHELL,
     SHELL_MUT,
     "[14] (f) ...and the row with no record draws the empty line, strip hidden"),
    ("MD", "a recordless row with a SHELL shows an empty strip (zero-width click target)",
     SHOW_STRIP,
     "        if true then row.strip:Show() else row.strip:Hide() end",
     "[14] (b) ...and its strip stays hidden (there are no bars to draw)"),
    ("ME", "a row with no record at all unhides the strip it never draws bars in",
     ELSE_HIDE, ELSE_HIDE_MUT,
     "[10] (h) ...a row with no record keeps no strip, no bars and no line"),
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
