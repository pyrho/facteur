#!/usr/bin/env python3
"""mutate-qm164.py -- prove the AH panel's row SELL PRESS (QM-164) is guarded.

QM-164 adds ONE press on a pile row: P.PostPlan first (the recorder's median, the
money floors, the eight gates), then ONE client post call (P.PostAuction, never a
confirm), and on ANY refusal the pre-fill of Blizzard's own sell frame. Each
mutant is ONE literal replacement in a copy of src; tools/harness/ahpanel.lua
must print a real `FAIL  <check name>` line naming the check below. The suite's
baseline is run FIRST: a red baseline refuses to score, because from there a
survivor and a broken check are the same reading.

  MA  the press ignores a PLAN refusal and posts anyway
  MB  a refused call is swallowed: no fallback, no fill
  MC  the in-flight guard is gone: two presses double-post
  MD  the combat gate is gone
  ME  one press makes TWO post calls
  MF  /fac debug drops the press outcome

Run:  python3 tools/harness/mutate-qm164.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: UI/Auction.lua: SellRow, FillSellFrame, PlanRow
-- anchors: Logic/Debug.lua: PostingLine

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

REPO = os.environ.get("QM_REPO",
                      os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", os.path.join(REPO, "tools", "harness"))
SRC = os.environ.get("QM_SRC", os.path.join(REPO, "src", "Facteur"))
MUT = os.path.join(os.environ.get("QM_MUT", os.path.join(REPO, "scratch", "qm-mut-qm164")), "qm164")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES",
                           os.path.join(os.path.expanduser("~"), ".local", "facteur-tooling",
                                        "node_modules"))

AUCTION = "UI/Auction.lua"
DEBUG = "Logic/Debug.lua"
SUITE = "ahpanel.lua"

# MA: the plan's refusal is ignored -- the press goes on to the call anyway.
PLAN_GATE = ('    local plan, why = P.PostPlan(PlanRow(row))\n'
             '    if type(plan) ~= "table" then')
# MB: the fallback is disarmed -- a refused call ends with no fill at all.
FALLBACK = ('    local filled, commodity, extra = Panel:FillSellFrame(plan)\n'
            '    if filled then')
# MC: the synchronous in-flight guard is gone (a re-entrant press posts again).
INFLIGHT = ('    if state.posting then\n'
            '        said(false, "already posting")')
# MD: the combat gate is gone (the pre-flight catches it, with the wrong sentence).
COMBAT = ('    if InCombat() then\n'
          '        said(false, "in combat")\n'
          '        return Refuse("in combat", "Not while in combat: nothing was posted.")')
# ME: one press makes two calls.
ONE_CALL = "    local ok, res, word, whyCall = P.PostAuction(plan)"
# MF: the debug section's press line is never written.
PRESS_LINE = '    if type(press) == "table" then\n        local what'

MUTANTS = [
    ("MA", "the press ignores a plan refusal and posts anyway", AUCTION,
     PLAN_GATE,
     '    local plan, why = P.PostPlan(PlanRow(row))\n'
     '    if false then',
     "[15] (a) ...and prints the PLAN's gate sentence, verbatim"),
    ("MB", "a refused call is swallowed -- no fallback and no fill", AUCTION,
     FALLBACK,
     '    local filled, commodity, extra = false, nil, nil\n'
     '    if false then',
     "[15] (c) a refused call falls back to the sell frame, not to silence"),
    ("MC", "the in-flight guard is gone: two presses double-post", AUCTION,
     INFLIGHT,
     '    if false then\n'
     '        said(false, "already posting")',
     "[15] (d) a press that re-enters from inside the call DOUBLE-POSTS nothing"),
    ("MD", "the combat gate is gone", AUCTION,
     COMBAT,
     '    if false then\n'
     '        said(false, "in combat")\n'
     '        return Refuse("in combat", "Not while in combat: nothing was posted.")',
     "[15] (e) ...says so, and remembers why"),
    ("ME", "one press makes TWO post calls", AUCTION,
     ONE_CALL,
     ONE_CALL + "\n    P.PostAuction(plan)",
     "[15] (b) the GO makes EXACTLY ONE posting call"),
    ("MF", "/fac debug drops the press outcome", DEBUG,
     PRESS_LINE,
     '    if false and type(press) == "table" then\n        local what',
     "[15] (f) a POSTED press is on /fac debug, with its call"),
]


def fresh(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    root = os.path.join(dst, "src")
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
        [NODE, os.path.join(HARNESS, "run.js"), addon_dir,
         os.path.join(HARNESS, "harness.lua"), os.path.join(HARNESS, SUITE)],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=1200,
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
        for line in (fails + errors)[:3]:
            print("         " + line[:170])
        return 2

    caught = survived = invalid = total = 0
    for tag, what, rel, old, new, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh(tag)
        target = os.path.join(root, rel)
        if not apply(target, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], rel))
            invalid += 1
            continue
        out = run_node(root)
        passes, fails, errors = counts(out)
        named = [l for l in fails if needle in l]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for line in errors[:1]:
                print("         " + line[:170])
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
