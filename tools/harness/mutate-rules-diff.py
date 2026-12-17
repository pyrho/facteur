#!/usr/bin/env python3
"""mutate-rules-diff.py -- prove the QM-202 differential can CATCH a difference.

A differential harness that prints AGREE everywhere is worthless evidence, and
one whose "expected" classes are labels rather than checks is worse than none.
Every mutant here breaks one half of the machinery and the suite must print a
real `FAIL  <check>` naming it.

Unlike the other mutate-* scripts this one patches the HARNESS (a comparison or
the adapter), and one patches Judge's own annotation, so each mutant copies BOTH
the harness dir and src into the scratch tree and runs THAT copy of run.js (a
mutated suite cannot be driven by the live harness).

  QA  the comparison stops looking at the quantity and what stays -> every
      `expected: model` case that only moved numbers goes AGREE ->
      "[5] expected class 'model': ... cases DIFF as declared"
  QB  the adapter sums the bank + mail numbers into the bags -> the plain case
      moves 50 units and the carried-numbers invariant dies ->
      "[7] the bank/mail numbers are carried, never summed into the move"
      (and the must-AGREE plain class goes DIFF -> "[4] must-agree class 'plain'")
  QC  the automatic call is forced to `keep` -> the ledger/surplus cases stop
      differing ->
      "[5] expected class 'model': ... cases DIFF as declared"
  QD  the ledger is NOT hidden while the automatic call is computed -> the
      QM-100 case stops differing ->
      "[5] expected class 'model': ... cases DIFF as declared"
  QE  Judge's row loses QM-200's "(you set keep)" annotation -> the wording
      class's evidence is gone ->
      "[5] expected wording class 'qm200': ... cases AGREE with the declared wording"
  QF  the resolver's `want` is one above the floor -> the differential must pin
      the NUMBER, not just "some number other than the old one" ->
      "[5] expected class 'model': ... cases DIFF as declared"

Run:  python3 tools/harness/mutate-rules-diff.py [tag ...]
CAUGHT / SURVIVED / INVALID mean what they mean in every other mutate script.
-- anchors: tools/harness/rules-diff.lua: decisionSame, Held, AutomaticVerdict
-- anchors: Logic/Judge.lua: CapSentence
-- suite:   rules-diff.lua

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm202"), "qm202")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES",
                           os.path.expanduser("~/.local/facteur-tooling/node_modules"))

SUITE = "rules-diff.lua"

# QA: the decision loses its two quantity halves.
DECISION_OK = """        local decisionSame = (old.route == new.route) and (old.moved == new.moved)
            and (old.kept == new.kept)"""
DECISION_BAD = """        local decisionSame = (old.route == new.route)"""

# QB: what the account holds is added to what the bags hold.
HELD_OK = """    local held = Held(ns, toon, itemID, entries)"""
HELD_BAD = """    local held = Held(ns, toon, itemID, entries)
    held = { bags = held.bags + held.bank + held.mail, bank = held.bank, mail = held.mail }"""

# QC: the automatic call is always "keep".
AUTO_OK = """    if not ok then return nil, tostring(verdict) end
    return verdict"""
AUTO_BAD = """    if not ok then return nil, tostring(verdict) end
    return "keep\""""

# QD: the ledger is folded into the automatic call instead of being the
# resolver's own rule.
HIDE_OK = """    db.overrides, db.sent = {}, nil"""
HIDE_BAD = """    db.overrides = {}"""

# QE: Judge stops saying the player set it (src, not the harness).
ANNOTATION_OK = """local function CapSentence(text, mine)
    if mine then return text .. " (you set keep)" end
    return text
end"""
ANNOTATION_BAD = """local function CapSentence(text, mine)
    return text
end"""

# QF: the resolver keeps one unit more than its floor (src/Core, not the
# harness). The differential must notice the NUMBER moved, not merely that the
# answer differs from the old whole-stack move.
WANT_OK = """    local want = (sink or gate ~= nil) and 0 or (floor or 0)"""
WANT_BAD = """    local want = (sink or gate ~= nil) and 0 or ((floor or 0) + ((floor or 0) > 0 and 1 or 0))"""

MUTANTS = [
    ("QA", "the comparison ignores the moved and kept quantities",
     "rules-diff.lua", [(DECISION_OK, DECISION_BAD)],
     "[5] expected class 'model'"),
    ("QB", "the adapter sums the bank and mail numbers into the bags",
     "rules-diff.lua", [(HELD_OK, HELD_BAD)],
     "[7] the bank/mail numbers are carried, never summed into the move"),
    ("QC", "the automatic call is forced to keep",
     "rules-diff.lua", [(AUTO_OK, AUTO_BAD)],
     "[5] expected class 'model'"),
    ("QD", "the ledger is not hidden while the automatic call is computed",
     "rules-diff.lua", [(HIDE_OK, HIDE_BAD)],
     "[5] expected class 'model'"),
    ("QE", "Judge's row loses QM-200's (you set keep) annotation",
     "Judge.lua", [(ANNOTATION_OK, ANNOTATION_BAD)],
     "[5] expected wording class 'qm200'"),
    ("QF", "the resolver's want is one above the floor",
     "Core/Rules.lua", [(WANT_OK, WANT_BAD)],
     "[5] expected class 'model'"),
]

# The fixture dir travels with the harness copy: run.js resolves fixtures/ next
# to the first harness file it is handed.
SKIP = {"__pycache__", "node_modules", "fixtures-bak"}


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    shutil.copytree(HARNESS, dst + "/harness", ignore=shutil.ignore_patterns(*SKIP))
    return dst


def apply(root, rel, pairs, suite_level):
    """Replace every (old, new) ONCE; False when a pattern is not there once."""
    if suite_level:
        path = os.path.join(root, "harness", rel)
    else:
        path = os.path.join(root, "src", rel if rel.startswith("Core/") else "Logic/" + rel)
    with open(path, encoding="utf-8", newline="") as fh:
        text = fh.read()
    for old, new in pairs:
        if text.count(old) != 1:
            print("         pattern %r appears %d times" % (old[:70], text.count(old)))
            return False
        text = text.replace(old, new, 1)
    with open(path, "w", encoding="utf-8", newline="") as fh:
        fh.write(text)
    return True


def run_node(root):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    harness = os.path.join(root, "harness")
    proc = subprocess.run(
        [NODE, harness + "/run.js", os.path.join(root, "src"), harness + "/harness.lua",
         harness + "/" + SUITE],
        cwd=harness, env=env, capture_output=True, text=True, encoding="utf-8",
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

    root = fresh_copy("baseline")
    passes, fails, errors = counts(run_node(root))
    print("baseline: %d PASS / %d FAIL" % (len(passes), len(fails)))
    if not passes or fails or errors:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        for l in (fails + errors)[:3]:
            print("         " + l[:170])
        return 2

    caught = survived = invalid = total = 0
    for tag, what, rel, pairs, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, rel, pairs, suite_level=(rel == "rules-diff.lua")):
            print("INVALID  %-3s APPLY FAILED: %s (not in %s exactly once)" % (tag, what, rel))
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
