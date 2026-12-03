#!/usr/bin/env python3
"""mutate-qm098.py -- prove the LOW STOCK notice, once around the loop.

QM-098: Judge.StockPass() answers "is the whole account short of what the floors
ask for?" ONCE; the window's notice above the footer, the shortfall column in
Settings and /fac debug's `stock` line all read that one pass. Each mutant is ONE
literal replacement in a copy of src; the suite that owns the behaviour (ux4)
must print a real `FAIL  <check name>` line that NAMES the check below.

  MA  "exactly enough" reads low (`<` becomes `<=`)  -> a fully stocked floor still shows the notice
  MB  the notice counts ITEMS where it must count UNITS -> `1 short` for a 34-unit hole
  MC  Syndicator off is silently fine (no `unknown`)  -> the dump says `none low`
  MD  the settings column prints the FLOOR            -> `-20` instead of `-34`
  ME  the strip's height never lifts what sits above   -> the hint/list/bulk bar sit UNDER the notice
  MF  demand sums the FLOOR, not each toon's shortfall  -> a toon that already holds some still "needs" 20
  MG  Synd.Stock drops the bank term                    -> the bank alt's units are not on hand
      (MF and MG are invisible to the zero-holder, bags-only fixtures of [13]/[14];
       only ux4 [15] -- partially held toons, units in bank and mail -- sees them)

Run:  python tools/harness/mutate-qm098.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED (the sweep fails on
           invalid > 0), never a skip.
-- anchors: Logic/Judge.lua: Judge
-- anchors: UI/Main.lua: Main
-- anchors: UI/Settings.lua: Settings
-- anchors: Logic/Syndicator.lua: Synd
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm098"), "qm098")
NODE = "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
NODE_PATH = "C:/Users/black/AppData/Local/hermes/profiles/mcnabb/cache/scratch/luacheck/node_modules"

JUDGE = "Logic/Judge.lua"
SYND = "Logic/Syndicator.lua"
MAIN = "UI/Main.lua"
SETTINGS = "UI/Settings.lua"

# The literal each mutant replaces (must occur exactly once in its file).
LOW_TEST = "missing = math.max(0, demand - onHand), low = onHand < demand }"
UNITS = "pass.missing = pass.missing + item.missing"
UNKNOWN = "pass.unknown = pass.unknown + 1"
COLUMN = 'row.short:SetText(("-%d"):format(item.missing))'
LIFT = "    return FOOT_H + (tonumber(Main.lowH) or 0)\n"
DEMAND = "for _, who in ipairs(roster) do demand = demand + who.need end"
STOCK_SUM = "onHand = onHand + (bags or 0) + (bank or 0) + (mail or 0)"

# (tag, what, file, old, new, needle that must appear in a FAIL line of ux4)
MUTANTS = [
    ("MA", "exactly enough reads LOW (onHand <= demand)", JUDGE, LOW_TEST,
     "missing = math.max(0, demand - onHand), low = onHand <= demand }",
     "onHand exactly equal to demand -> no window line"),
    ("MB", "the notice counts items where it must count units", JUDGE, UNITS,
     "pass.missing = pass.missing + 1",
     "the pass answers missing == 34"),
    ("MC", "Syndicator off is silently fine: no unknown is ever counted", JUDGE, UNKNOWN,
     "pass.unknown = pass.unknown + 0",
     "the dump says unknown, never 0 short"),
    ("MD", "the settings column prints the floor, not the shortfall", SETTINGS, COLUMN,
     'row.short:SetText(("-%d"):format(item.floor))',
     "the settings row shows -34"),
    ("ME", "Main.Lift ignores the strip: nothing above the footer moves up", MAIN, LIFT,
     "    return FOOT_H\n",
     "the hint line and the list end at or above the strip's top"),
    ("MF", "demand sums the floor (20 each), not each toon's shortfall", JUDGE, DEMAND,
     "for _, who in ipairs(roster) do demand = demand + floor end",
     "[15] A: partially held: demand is the sum of SHORTFALLS (47), not of floors (60)"),
    ("MG", "Synd.Stock forgets the bank: the bank alt's units are not on hand", SYND, STOCK_SUM,
     "onHand = onHand + (bags or 0) + (mail or 0)",
     "[15] B: units in the bank and in mail are on hand (26 + 8 = 34)"),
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
    for tag, what, rel, old, new, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, rel, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once" % (tag, old[:60], rel))
            invalid += 1
            continue
        out = run_node(root, "ux4.lua")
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
