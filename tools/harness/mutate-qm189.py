#!/usr/bin/env python3
"""mutate-qm189.py -- prove the BANK category (QM-189) is tested, not just wired.

QM-189 adds `bank` as a real verdict behind ONE switch (ns.db.flags.bank, absent
= OFF): the player's own call with NO destination (no mail, no ledger), a chip
that exists only while the switch is on, its own colour/tag/word/section label,
and a /fac debug line. The gate's real risk is not a typo: it is that one of the
nine wirings is MISSING and every suite still reads green.

Each mutant is a literal replacement in a copy of src; its suite must print a
real `FAIL  <check name>` line naming the check below. THE BASELINE RUNS FIRST:
a red baseline refuses to score, because from there a survivor and a broken
check are the same reading.

  MA  DeliveryTo accepts `bank` -> a bank row that names a toon is treated as a
      delivery -> "[10] DeliveryTo refuses a bank row that names a toon"
  MB  VerdictOf ignores the switch -> a saved bank call survives the flag going
      off -> "[10] ...so the saved bank row reads the automatic verdict (vendor), not bank"
  MC  SetOverride writes a SECOND ledger (ns.db.bank) beside ns.db.overrides ->
      "[10] ...and creates NO second ledger (ns.db.bank stays nil)"
  MD  the normal toon's chip cycle drops BANK -> the stop is unreachable by
      clicking -> "[11] a chip click out of KEEP lands on BANK"
  ME  the override gate ignores the switch -> a bank call is written while the
      category is off -> "[10] flag off: a bank override is refused"
  MF  CycleList ignores the switch -> the bank alt keeps the VAULT stop with the
      category off -> "[11] ...with the category off the walk skips VAULT"

Run:  python3 tools/harness/mutate-qm189.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or a pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Judge.lua: DeliveryTo, VerdictOf, SetOverride, BankOn
-- anchors: UI/Main.lua: CYCLE_NORMAL, CYCLE_BANKALT, CycleList
-- suite:   qm183.lua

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
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm189"), "qm189")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES",
                           os.path.expanduser("~/.local/facteur-tooling/node_modules"))

JUDGE = "Logic/Judge.lua"
MAIN = "UI/Main.lua"

# MA: the delivery whitelist gains `bank`.
DELIVER_OK = ('    if verdict ~= "mail" and verdict ~= "auction" '
              'and verdict ~= "disenchant" then return nil end\n')
DELIVER_BAD = ('    if verdict ~= "mail" and verdict ~= "auction" '
               'and verdict ~= "disenchant" and verdict ~= "bank" then return nil end   -- MUTANT MA\n')

# MB: the verdict path stops asking the switch.
OVERRIDE_OK = '    if ov and ov.verdict == "bank" and not BankOn() then ov = nil end\n'
OVERRIDE_BAD = '    -- MUTANT MB: the switch is not asked\n'

# MC: a second bank ledger written beside the one override table.
LEDGER_OK = '    if type(ns.db.overrides) ~= "table" then ns.db.overrides = {} end\n'
LEDGER_BAD = ('    if type(ns.db.overrides) ~= "table" then ns.db.overrides = {} end\n'
              '    ns.db.bank = ns.db.bank or {}   -- MUTANT MC: a second ledger\n')

# MD: the normal toon's chip cycle loses the BANK stop.
CYCLE_OK = 'local CYCLE_NORMAL = { "keep", "mail", "disenchant", "vendor" }\n'
CYCLE_BAD = 'local CYCLE_NORMAL = { "keep", "disenchant", "vendor" }   -- MUTANT MD\n'

# ME: the write gate stops asking the switch.
WRITE_OK = ('    if verdict == "bank" and not BankOn() then\n'
            '        return false, "the bank category is off"\n'
            '    end\n')
WRITE_BAD = '    -- MUTANT ME: a bank call is written with the category off\n'

# MF: the chip row is drawn whatever the switch says.
LIST_OK = ('local function CycleList()\n'
           '    if IsBankAlt() then\n'
           '        if BankOn() then return CYCLE_BANKALT end\n'
           '        return CYCLE_NO_BANK\n'
           '    end\n'
           '    return CYCLE_NORMAL\n'
           'end\n')
LIST_BAD = ('local function CycleList()\n'
            '    if IsBankAlt() then return CYCLE_BANKALT end\n'
            '    return CYCLE_NORMAL\n'
            'end   -- MUTANT MF\n')

MUTANTS = [
    ("MA", "DeliveryTo accepts a bank row as a delivery",
     JUDGE, [(DELIVER_OK, DELIVER_BAD)], "qm183.lua",
     "DeliveryTo refuses a bank row that names a toon"),
    ("MB", "the verdict ignores the switch",
     JUDGE, [(OVERRIDE_OK, OVERRIDE_BAD)], "qm183.lua",
     "so the saved bank row reads the automatic verdict"),
    ("MC", "a second bank ledger beside the override table",
     JUDGE, [(LEDGER_OK, LEDGER_BAD)], "qm183.lua",
     "creates NO second ledger"),
    ("MD", "the chip cycle drops bank",
     MAIN, [(CYCLE_OK, CYCLE_BAD)], "qm183.lua",
     "a chip click out of KEEP lands on BANK"),
    ("ME", "the override gate ignores the switch",
     JUDGE, [(WRITE_OK, WRITE_BAD)], "qm183.lua",
     "flag off: a bank override is refused"),
    ("MF", "the chip row ignores the switch",
     MAIN, [(LIST_OK, LIST_BAD)], "qm183.lua",
     "with the category off the walk skips VAULT"),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


def apply(root, rel, pairs):
    """Replace every (old, new) ONCE; False when a pattern is not there exactly once."""
    path = os.path.join(root, rel)
    with open(path, encoding="utf-8", newline="") as fh:
        text = fh.read()
    for old, new in pairs:
        if text.count(old) != 1:
            print("         pattern %r appears %d times" % (old[:60], text.count(old)))
            return False
        text = text.replace(old, new, 1)
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(text)
    return True


def run_node(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/" + suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=2400,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def counts(out):
    lines = out.splitlines()
    passes = [l for l in lines if l.startswith("PASS")]
    fails = [l for l in lines if l.startswith("FAIL")]
    errors = [l for l in lines if l.startswith("RUN error") or "LOAD error" in l
              or l.startswith("SYNTAX")]
    return passes, fails, errors


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)

    # ---- the baseline: an unmutated tree must be green, or nothing is scored.
    root = fresh_copy("baseline")
    passes, fails, errors = counts(run_node(root, "qm183.lua"))
    print("baseline: %d PASS / %d FAIL" % (len(passes), len(fails)))
    if not passes or fails or errors:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        for l in (fails + errors)[:3]:
            print("         " + l[:170])
        return 2

    caught = survived = invalid = total = 0
    for tag, what, rel, pairs, suite, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, rel, pairs):
            print("INVALID  %-3s APPLY FAILED: %s (not in %s exactly once)" % (tag, what, rel))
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
                  % (tag, what, len(passes), len(fails), named[0][:150]))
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
