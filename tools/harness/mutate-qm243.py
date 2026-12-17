#!/usr/bin/env python3
"""mutate-qm243.py -- prove the fade slider's two promises cannot be quietly
reverted: the hover LIFT, and the clamp on READ.

QM-243 added `ns.Fade` (Core) -- one number (`ns.db.fade`), one reader, one
writer -- plus the SETTINGS slider, the hover pair on the window and (until
QM-250) the side panels that wore the same value. Three mutants break exactly
one promise each and qm243.lua must print a real `FAIL  <check name>` naming it:

  MA  the window's OnEnter no longer lifts the fade -- CAUGHT by [3]
      (the "hover restores full opacity" behaviour the card is built on)
      QM-248: this mutant SURVIVED for one release because qm243 [3] pumped the
      whole timer queue, and the 0.25 s presence fallback lifts the window by
      itself as soon as `__mouseOver` is true -- the emptied handler was masked.
      [3] now isolates the handler (eases are 0.18/12 = 0.015 s; the poll's
      one-shots are dropped by delay for that subcase, and [3b] pins the fallback
      separately). If [3] ever goes back to a plain settle() before the arrival
      check, this mutant goes green again: re-read the [3a] filter, do not
      weaken the expectation.
  MB  the READ skips the clamp (tonumber(value) or 1.00) -- CAUGHT by [4]
      (0.2 below the floor would be drawn at 20 %, an unreadable window)
  MC  a panel registers itself AFTER its build (`ns.Fade.Watch(frame)` right
      after the bank panel's CreateFrame) -- CAUGHT by [2]. QM-250 made the
      panels opaque on purpose, so this is the mutation that puts the old
      behaviour back: a 0.60 window beside a panel that also dims to 0.60 (and
      that lifts the window from its own cursor) is the disagreement [2] names.

The unmutated tree is scored FIRST: a red baseline refuses to score, because
from a red baseline a survivor and a broken check read the same.

Run:  python3 tools/harness/mutate-qm243.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran, or the pattern is not in the file EXACTLY ONCE.
           An unappliable mutant is a RED, never a skip.
-- anchors: Core/Core.lua: Fade.Watch, Fade.Value, Fade.Hover, Fade.Clamp
-- anchors: UI/Bank.lua: Build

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

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm243"), "qm243")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

CORE = "Core/Core.lua"
BANK = "UI/Bank.lua"
SUITE = "qm243.lua"

# The lift, verbatim from Fade.Watch: the window's own OnEnter/OnLeave pair.
HOVER = """    if type(frame.SetScript) == "function" then
        frame:SetScript("OnEnter", function() Fade.Hover(true) end)
        frame:SetScript("OnLeave", function() Fade.Hover(false) end)
    end"""
# The handler without its lift: the pair is there, the alpha never moves (the
# shape a "it never gets brighter" report would find).
NO_HOVER = """    if type(frame.SetScript) == "function" then
        frame:SetScript("OnEnter", function() end)
        frame:SetScript("OnLeave", function() Fade.Hover(false) end)
    end"""

# The read, clamped.
CLAMPED = "    return Fade.Clamp(db and db.fade)"
# The read with the clamp skipped: a hand-edited 0.2 is drawn at 0.2.
UNCLAMPED = "    return tonumber(db and db.fade) or Fade.CEIL"

# QM-250: the panel registration this card deleted, re-added AFTER the build --
# the shape a "make the panels fade again" edit would take. Anchored on the
# panel's own CreateFrame, because the QM-243 block MC used to patch is gone.
PANEL_BUILD = '    frame = CreateFrame("Frame", "FacteurBankPanel", UIParent)'
PANEL_REREGISTER = PANEL_BUILD + """
    if ns.Fade and type(ns.Fade.Watch) == "function" then ns.Fade.Watch(frame) end"""

MUTANTS = [
    ("MA", "the window's OnEnter no longer lifts the fade",
     CORE, HOVER, NO_HOVER,
     SUITE, "[3] OnEnter lifts the window to 1.00"),
    ("MB", "the read skips the clamp (a save at 0.2 draws at 20 %)",
     CORE, CLAMPED, UNCLAMPED,
     SUITE, "[4] a save with fade = 0.2 reads 1.00"),
    ("MC", "the bank panel registers itself after its build (it fades again, and lifts the window)",
     BANK, PANEL_BUILD, PANEL_REREGISTER,
     SUITE, "[2] the bank panel builds and does NOT wear the window's fade"),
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


def run_node(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua",
         HARNESS + "/" + suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=900,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def counts(out):
    lines = out.splitlines()
    passes = [l for l in lines if l.startswith("PASS")]
    fails = [l for l in lines if l.startswith("FAIL")]
    errors = [l for l in lines
              if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
    return passes, fails, errors


def main():
    only = set(sys.argv[1:] or [])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)

    # ---- baseline: the unmutated tree must be green, or nothing scores
    root = fresh("baseline-qm243")
    out = run_node(root, SUITE)
    passes, fails, errors = counts(out)
    print("baseline %-11s: %d PASS / %d FAIL" % (SUITE, len(passes), len(fails)))
    if not passes or fails or errors:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        for l in (fails + errors)[:3]:
            print("         " + l[:170])
        return 2

    caught = survived = invalid = total = 0
    for tag, what, fname, old, new, suite, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh(tag)
        target = os.path.join(root, fname)
        if not apply(target, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], fname))
            invalid += 1
            continue
        out = run_node(root, suite)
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
