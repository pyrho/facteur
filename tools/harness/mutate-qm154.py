#!/usr/bin/env python3
"""mutate-qm154.py -- prove the AH panel's trend strip: VOLUME bars, PRICE line.

QM-154, UI/Auction.lua: the strip's bars are the scan's VOLUME scaled to the
window's OWN volume range, the line is its MEDIAN price on its OWN median range
(a shared range would lie about one of them), a scan with no sample draws
neither, and the strip tooltip names both scales per scan. The guards are
tools/harness/ahpanel.lua's block [10] checks.

  MA  bars scale from the PRICE window instead of the volume one
  MB  the line scales from the VOLUME window instead of the medians
  MC  a missing sample draws a (1 px, zero-step) bar instead of nothing

Run:  python3 tools/harness/mutate-qm154.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: UI/Auction.lua: VolH, PriceH, LayoutRow
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm154"), "qm154")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

PANEL = "UI/Auction.lua"
SUITE = "ahpanel.lua"

# The bar's range: the volume window (QM-154's half of the redraw).
VOLH = "local function VolH(mk, v) return BarH(mk.vLo, mk.vHi, v) end"
# The line's range: the median window.
PRICEH = "local function PriceH(mk, v) return BarH(mk.pLo, mk.pHi, v) end"
# The hole guard at the bar's draw site (the `if v then` two lines below is the
# OTHER half of it, and occurs once only inside this block: MarketOf's own
# `if v then` is not preceded by `local v = rec and`).
HOLE = ("            local rec = mk.shown[i]\n"
        "            local v = rec and Sample(rec.units)\n"
        "            if bar then\n"
        "                if v then\n")

# (tag, what, old, new, the check the suite must FAIL on)
MUTANTS = [
    ("MA", "bars scale from the price window instead of the volume one",
     VOLH, VOLH.replace("BarH(mk.vLo, mk.vHi, v)", "BarH(mk.pLo, mk.pHi, v)"),
     "[10] (a) ...bars follow the VOLUME window (falling 12,7,1) while the line rises 1,7,12"),
    ("MB", "the line scales from the volume window instead of the medians",
     PRICEH, PRICEH.replace("BarH(mk.pLo, mk.pHi, v)", "BarH(mk.vLo, mk.vHi, v)"),
     "[10] (b) rising prices: the LINE follows the medians at 1,5,9,12 (not the mins)"),
    ("MC", "a missing sample draws a bar instead of nothing",
     HOLE,
     ("            local rec = mk.shown[i]\n"
      "            local v = rec and (Sample(rec.units) or 0)\n"
      "            if bar then\n"
      "                if rec then\n"),
     "[10] (c) a scan with no sample draws NO bar (the hole stays a hole)"),
]


def fresh(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    root = dst + "/src"
    shutil.copytree(SRC, root)
    return root


def apply(path, old, new):
    """Replace `old` by `new` ONCE; False when `old` is not there exactly once."""
    with open(path, encoding="utf-8", newline="") as fh:
        text = fh.read()
    if text.count(old) != 1:
        return False
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(text.replace(old, new, 1))
    return True


def run_node(addon_dir):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua",
         HARNESS + "/" + SUITE],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=900,
    )
    return proc.stdout + proc.stderr


def counts(out):
    lines = out.splitlines()
    passes = [l for l in lines if l.startswith("PASS")]
    fails = [l for l in lines if l.startswith("FAIL")]
    errors = [l for l in lines
              if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
    return passes, fails, errors


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)

    # ---- the baseline: an unmutated tree must be green, or nothing is scored.
    root = fresh("baseline")
    out = run_node(root)
    passes, fails, errors = counts(out)
    print("baseline: %d PASS / %d FAIL" % (len(passes), len(fails)))
    if not passes or fails or errors:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        for l in (fails + errors)[:3]:
            print("         " + l[:170])
        return 2

    caught = survived = invalid = total = 0
    for tag, what, old, new, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh(tag)
        target = os.path.join(root, PANEL)
        if not apply(target, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], PANEL))
            invalid += 1
            continue
        out = run_node(root)
        passes, fails, errors = counts(out)
        named = [l for l in fails if needle in l]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in errors[:1]:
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
