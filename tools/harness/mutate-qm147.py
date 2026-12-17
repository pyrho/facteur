#!/usr/bin/env python3
"""mutate-qm147.py -- prove the bank alt's shortfall BUY panel (QM-147) is guarded.

QM-147 ships the AH panel's shortfall block: one row per floored item the account
is short of and the client can quote, on the BANK ALT only, with ONE press that
is pre-flighted through Logic/Buy.lua before it sends anything. Each mutant is
ONE literal replacement in a copy of src; tools/harness/ahpanel.lua must print a
real `FAIL  <check name>` line naming the check below. The suite's baseline is
run FIRST: a red baseline refuses to score, because from there a survivor and a
broken check are the same reading.

  MA  the shortfall block shows on a NON-bank toon        (the QM-029 gate)
  MB  the press skips B.PreFlight and buys the quote      (the gate sentence)
  MC  the commodity handoff stages 99 units, not the shortfall
  MD  a pre-flight refusal buys the quote anyway
  ME  a partial market stages nothing instead of the one unit that exists
  MF  the combat gate on the press is dropped

Run:  python3 tools/harness/mutate-qm147.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: UI/Auction.lua: OnBank, Panel:BuyRow, Cover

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm147"), "qm147")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

PANEL = "UI/Auction.lua"
SUITE = "ahpanel.lua"

BANK_GATE = "    return ns.SameToon(name, ns.PlayerName())"
PREFLIGHT = "    local ok, why, plan = B.PreFlight(itemID, want)"
BUY_SEND = '        local okQuantity = pcall(trigger, ahf, event, plan.units)'
REFUSAL = ('    if ok ~= true or type(plan) ~= "table" then\n'
           '        local said = tostring((d.plan == nil and d.why) or why or "the pre-flight refused it")')
PARTIAL = ('        local n = Cover(why)\n'
           '        if n and n > 0 and n < want then')
COMBAT = ('    if InCombat() then\n'
          '        local text = "Not staged: leave combat, then press BUY again."')

# (tag, what, old, new, the check the suite must FAIL on)
MUTANTS = [
    ("MA", "the shortfall block shows on a non-bank toon", BANK_GATE,
     "    return true",
     "[13] (a) a NON-bank toon draws no shortfall row, asks nothing, and the pile is unchanged"),
    ("MB", "the press skips the pre-flight and buys the quote", PREFLIGHT,
     "    local ok, why, plan = true, nil, B.Quote(itemID, want)",
     "[13] (b) a pre-flight refusal returns false and buys NOTHING"),
    ("MC", "the commodity handoff stages 99 units, not the shortfall", BUY_SEND,
     '        local okQuantity = pcall(trigger, ahf, event, 99)',
     "[13] (c) commodity selects its native detail page and exact quantity"),
    ("MD", "a pre-flight refusal stages the quote anyway", REFUSAL,
     ('    if ok ~= true and type(B.Quote) == "function" then\n'
      '        local q = B.Quote(itemID, want)\n'
      '        if q then ok, plan = true, q end\n'
      '    end\n'
      '    if ok ~= true or type(plan) ~= "table" then\n'
      '        local said = tostring((d.plan == nil and d.why) or why or "the pre-flight refused it")'),
     "[13] (b) a pre-flight refusal returns false and buys NOTHING"),
    ("ME", "a partial market stages nothing instead of the one unit that exists", PARTIAL,
     '        local n = Cover(why)\n        if false then',
     "[13] (d) ...the partial quote is staged, no unit is bought, row stays"),
    ("MF", "the press's own combat gate is dropped (the logic's still refuses, the panel's sentence is gone)", COMBAT,
     '    if false then\n        local text = "Not staged: leave combat, then press BUY again."',
     "[13] (e) ...in the panel's own words, not the pre-flight's"),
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
