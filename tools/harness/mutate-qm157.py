#!/usr/bin/env python3
"""mutate-qm157.py -- prove a planless shortfall row still draws and refuses out loud.

QM-157: every item the buy query lists draws a row on the bank alt's AH panel,
quoted or not. A row with no live quote says so ("no live quote yet", or the
recorder's "last scan ... no live listings"), and its BUY press refuses with the
gate sentence the row carries (the query's own `why` first, today's pre-flight
second), prints it in chat and records it in Info().lastBlock/lastBuy. Each
mutant is ONE literal replacement in a copy of src; tools/harness/ahpanel.lua
must print a real `FAIL  <check name>` line naming the check below. The suite's
baseline is run FIRST: a red baseline refuses to score, because from there a
survivor and a broken check are the same reading.

  MA  a planless row is dropped again (the QM-156 behaviour)
  MB  a planless press buys nothing but says nothing (the row's own gate
      sentence is never spoken -- it falls back to the pre-flight's words)
  MC  Info().buyRows stops counting the planless rows (the /fac debug line and
      the drawn rows disagree)

Run:  python3 tools/harness/mutate-qm157.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: UI/Auction.lua: Panel.Shortfalls, Panel:BuyRow, Panel.Info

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm157"), "qm157")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

PANEL = "UI/Auction.lua"
SUITE = "ahpanel.lua"

# The planless push in Panel.Shortfalls (unique through its `plan = nil` line).
DROP_ROW = (
    "                    out[#out + 1] = {\n"
    "                        itemID = id, want = left, floor = tonumber(r.floor) or 0,\n"
    "                        bought = bought, plan = nil, cover = left, line = line,"
)
# The row-why preference in Panel:BuyRow's refusal branch: the row's OWN gate
# sentence (d.why) is spoken before the pre-flight's words.
PRESS_SAYS = ('        local said = tostring((d.plan == nil and d.why) or why or "the pre-flight refused it")')
# The /fac debug row count in Panel.Info.
BUYROWS = "        buyRows = #(state.shorts or {}),"

# (tag, what, old, new, the check the suite must FAIL on)
MUTANTS = [
    ("MA", "a planless row is dropped again", DROP_ROW,
     DROP_ROW.replace("out[#out + 1] = {", "local droppedQM157 = {", 1),
     "[13] (a) a short item the house has never searched still draws a row"),
    ("MB", "a planless press buys nothing but says nothing (the row's sentence is never spoken)",
     PRESS_SAYS,
     '        local said = tostring(why or "the pre-flight refused it")',
     "[13] (a) ...and the row visibly names the failed pre-flight"),
    ("MC", "buyrows= stops counting the planless rows", BUYROWS,
     ("        buyRows = (function() local n = 0\n"
      "            for i = 1, #(state.shorts or {}) do\n"
      "                if type((state.shorts[i] or {}).plan) == \"table\" then n = n + 1 end\n"
      "            end\n"
      "            return n end)(),"),
     "[13] (a) a short item the house has never searched still draws a row"),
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
