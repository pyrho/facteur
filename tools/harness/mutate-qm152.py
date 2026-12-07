#!/usr/bin/env python3
"""mutate-qm152.py -- prove the AH panel's numbers name the AGE of their data.

QM-152: while a scan runs the panel can only be drawing the PREVIOUS record
(Logic/Market.lua commits ONE record, at `Finish` -> `Commit`), so every price
line carries ONE provenance marker naming that record's age, and a row the scan
has no record of says so (the empty state) instead of drawing a number. Each
mutant is ONE literal replacement in a copy of src; tools/harness/ahpanel.lua
must print a real `FAIL  <check name>` line naming the check below. The suite's
baseline is run FIRST: a red baseline refuses to score, because from there a
survivor and a broken check are the same reading.

  MA  the marker is skipped while a scan runs (the numbers render bare again)
  MB  the empty-history branch draws a NUMBER instead of the empty state
  MC  the panel always believes a scan is running, so the marker survives the
      commit and leaks into the idle draw
  MD  the marked line is not fitted to its box (the QM-139 width rule is gone)

Run:  python3 tools/harness/mutate-qm152.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: UI/Auction.lua: Panel.ScanMark, Panel.PriceLine, Panel.Scanning
"""
import os
import shutil
import subprocess
import sys

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm152"), "qm152")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

PANEL = "UI/Auction.lua"
SUITE = "ahpanel.lua"

# The marker decision in Panel.PriceLine (the composition's only append site).
MARK_DECISION = (
    "    local text = MarketLine(mk, now)\n"
    "    local mark = scanning and ScanMark(now, mk.lastT) or nil\n"
)
# The empty state in Panel.Draw's PASS 1 (the two lines that write it).
EMPTY_STATE = (
    "            rawset(row, \"__markettext\", EMPTY_LINE)\n"
    "            row.market:SetText(EMPTY_LINE)\n"
)
# The reader's answer: `Scanning()` is the ONE gate on the marker.
SCANNING = (
    "    local ok, a = pcall(M.ScanActive)\n"
    "    return ok and a == true\n"
)
# The market line's fit inside QM-139's width rule (Panel.Lay's PASS 2).
MARKET_FIT = (
    "            local _, cm = FitText(row.market, rawget(row, \"__markettext\") or \"\", Wr - 35)\n"
    "            if cm then\n"
)

# (tag, what, old, new, the check the suite must FAIL on)
MUTANTS = [
    ("MA", "the marker is skipped while a scan runs (numbers render bare)",
     MARK_DECISION,
     "    local text = MarketLine(mk, now)\n"
     "    local mark = nil\n",
     "[14] (a) the market line ends with the LAST record's age"),
    ("MB", "the empty-history branch draws a number instead of the empty state",
     EMPTY_STATE,
     "            rawset(row, \"__markettext\", (\"%dc\"):format(0))\n"
     "            row.market:SetText((\"%dc\"):format(0))\n",
     "[14] (b) no record + a scan: the empty state, and not one digit"),
    ("MC", "the panel always thinks a scan runs: the marker survives the commit",
     SCANNING,
     "    local ok, a = pcall(M.ScanActive)\n"
     "    return true\n",
     "[14] (c) after the commit the marker is GONE"),
    ("MD", "the marked line is not fitted to its box (QM-139's rule is gone)",
     MARKET_FIT,
     "            local cm = false\n"
     "            row.market:SetText(rawget(row, \"__markettext\") or \"\")\n"
     "            if cm then\n",
     "[14] (e) ...and no line exceeds the box it was anchored in"),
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
