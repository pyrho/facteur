#!/usr/bin/env python3
"""mutate-qm109.py -- prove the scrollable "Everyone needs" list is measured, not decorated.

QM-109: the Settings floors list is a window of FLOOR_VISIBLE (5) whole rows over
the name-sorted floors. The wheel and the rail's thumb move it one row at a time
through ONE setter (SetFloorOffset); RefreshFloors clamps the offset
(ClampOffset), draws row i from list[offset + i], paints the shortfall column from
that same entry, and writes the header count `<dot> N`. The "+N more - clear one to
see the next" sentence is gone. ux4's block [17] must print a real
`FAIL  <check name>` line that names the check below.

  M1  the scroll clamp is off by one (n - FLOOR_VISIBLE + 1)
      -> 20 notches down overshoot to offset 8 (kills the "stop at 12 - 5 = 7" check)
  M2  the header count is hardcoded to 3
      -> twelve floors still say 3 (kills the "header count reads '<dot> 12'" check)
  M3  the "+N more - clear one to see the next" sentence is restored
      -> a line of text tells the player to clear an item to read the next one
         (kills the "no text on the page says 'see the next'" check)
  M4  the rows are drawn from the un-scrolled index (list[i], not list[offset + i])
      -> the shortfall column (and the name) belong to row i of the list, not of
         the window (kills the "that row shows -34 after the scroll" check)

Run:  python tools/harness/mutate-qm109.py [tag ...]
CAUGHT   = the run printed real `FAIL  ` lines naming EVERY expected check.
SURVIVED = PASS lines and no FAIL naming one of them.
INVALID  = the mutant does not parse (check.js), the suite never ran (no
           PASS/FAIL), or the pattern is not in the file EXACTLY ONCE. An
           unappliable mutant is a RED (the sweep fails on invalid > 0), never a skip.
-- anchors: UI/Settings.lua: ClampOffset, SetFloorOffset, PaintFloorRail
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm109"), "qm109")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

ST = "UI/Settings.lua"

# The literals each mutant replaces (each must occur exactly once in its file).
CLAMP = "    return math.max(0, math.min(floorUI.offset, n - FLOOR_VISIBLE))"
COUNT = r'    floorUI.count:SetText(("\194\183 %d"):format(#list))'
RAIL_CALL = "    PaintFloorRail(#list)"
ROW_ENTRY = "local row, e = floorUI.rows[i], list[floorUI.offset + i]"

SENTENCE = (
    "    if #list > FLOOR_VISIBLE then\n"
    "        local more = ns.FontString(frame, nil, \"OVERLAY\", \"GameFontNormalSmall\")\n"
    "        more:SetText((\"+%d more - clear one to see the next\"):format(#list - FLOOR_VISIBLE))\n"
    "    end\n"
)

CLAMP_CHECK = "[17] wheel: 20 notches down stop at offset 12 - 5 = 7"
COUNT_CHECK = "[17] 12 floors: the header count reads"
SENTENCE_CHECK = "[17] no text on the page says 'see the next'"
SHORT_CHECK = "[17] shortfall: that row shows -54 after the scroll"

# (tag, what, file, old, new, needles that must appear in FAIL lines)
MUTANTS = [
    ("M1", "the scroll clamp is off by one (n - FLOOR_VISIBLE + 1)", ST, CLAMP,
     "    return math.max(0, math.min(floorUI.offset, n - FLOOR_VISIBLE + 1))", (CLAMP_CHECK,)),
    ("M2", "the header count is hardcoded to 3", ST, COUNT,
     r'    floorUI.count:SetText(("\194\183 %d"):format(3))', (COUNT_CHECK,)),
    ("M3", "the '+N more - clear one to see the next' sentence is restored", ST, RAIL_CALL,
     SENTENCE + RAIL_CALL, (SENTENCE_CHECK,)),
    ("M4", "rows (and the shortfall column) drawn from the un-scrolled index", ST, ROW_ENTRY,
     "local row, e = floorUI.rows[i], list[i]", (SHORT_CHECK,)),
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


def env():
    e = dict(os.environ)
    e["NODE_PATH"] = NODE_PATH
    return e


def parses(addon_dir):
    """check.js first: a mutant that does not even load is INVALID, not CAUGHT."""
    proc = subprocess.run([NODE, HARNESS + "/check.js", addon_dir], cwd=HARNESS, env=env(),
                          capture_output=True, text=True, encoding="utf-8", errors="replace",
                          timeout=300)
    return proc.returncode == 0, (proc.stdout + proc.stderr)


def run_node(addon_dir, suite):
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/" + suite],
        cwd=HARNESS, env=env(), capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=900,
    )
    return proc.stdout + proc.stderr


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = total = 0
    for tag, what, rel, old, new, needles in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, rel, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], rel))
            invalid += 1
            continue
        ok, chk = parses(root)
        if not ok:
            print("INVALID  %-3s %s -- the mutant does not parse (check.js)" % (tag, what))
            for l in chk.splitlines()[:1]:
                print("         " + l[:170])
            invalid += 1
            continue
        out = run_node(root, "ux4.lua")
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines
                     if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
        named = {needle: [l for l in fails if needle in l] for needle in needles}
        missing = [needle for needle in needles if not named[needle]]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in run_error[:1]:
                print("         " + l[:170])
            invalid += 1
        elif not missing:
            print("CAUGHT   %-3s %s\n         %d PASS / %d FAIL -- %s"
                  % (tag, what, len(passes), len(fails),
                     " | ".join(named[n][0][:110] for n in needles)))
            caught += 1
        else:
            print("SURVIVED %-3s %s\n         %d PASS / %d FAIL (no FAIL naming %s)"
                  % (tag, what, len(passes), len(fails), repr(missing)))
            for l in fails[:2]:
                print("         " + l[:170])
            survived += 1
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
