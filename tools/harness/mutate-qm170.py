#!/usr/bin/env python3
"""mutate-qm170.py -- prove the agg read path's memo (QM-170) is tested.

QM-170: every stored scan is ONE packed `agg` string (the player's largest:
379,614 chars, ~15,000 items) and `M.Series` walked the WHOLE string per item,
six rows times every stored scan on every redraw -- the client's addon CPU
profiler showed Facteur at 83% / 7 fps. The fix decodes a scan ONCE into a
session-side sparse id index (two numbers per 8 segments), bounded and swept,
and answers with a binary search plus at most 8 segment parses. Each mutant is
a literal replacement in a copy of src; tools/harness/market.lua must print a
real `FAIL  <check name>` line naming the check below. The baseline is run
FIRST: a red baseline refuses to score, because from there a survivor and a
broken check are the same reading.

  MA  the memo is skipped -- every lookup rebuilds the index (parse per lookup,
      the defect class this card exists for)
      -> "[20] (a) six rows plus a second draw decode the scan ONCE"
  MB  a lookup that finds no match answers the block's first record: a hit for
      an id the string does not contain
      -> "[20] (b) an id the string does not hold is a HOLE, not a hit"
  MC  every scan shares ONE index (the second scan answers the first's numbers)
      -> "[20] (c) a second scan decodes on its own and both points answer"
  MD  the sweep never drops a scan the save no longer holds (the index outlives
      the record)
      -> "[20] (d) a pruned scan's index is dropped and the live ones stay"
  ME  the ascending check is dropped, so an unsorted record is answered through
      the binary search instead of the linear walk
      -> "[20] (e) a descending (dirty) record still answers, through the linear walk"

Run:  python3 tools/harness/mutate-qm170.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or a pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Market.lua: AggIndex, AggOf, AggBuild, AggSweep
-- suite:   market.lua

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm170"), "qm170")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES",
                           os.path.expanduser("~/.local/facteur-tooling/node_modules"))

MARKET = "Logic/Market.lua"
SUITE = "market.lua"

# MA: the memo hit is dropped, so every AggIndex call rebuilds (parse per lookup).
MEMO_OK = (
    "    local ent = AggMemo[scan]\n"
    "    if ent and ent.src == str then return ent end\n"
    "    AggSweep()\n"
    "    ent = AggMemo[scan]\n"
    "    if ent and ent.src == str then return ent end      -- the sweep kept it\n"
)
MEMO_BAD = (
    "    AggSweep()\n"
    "    local ent = nil\n"
)

# MB: the block scan answers its FIRST record when the id is not there.
LOOKUP_OK = (
    "        if got == id then\n"
    "            return { min = min, n = n, units = units, median = median, d5 = d5 }\n"
    "        end\n"
    "        pos = e + 1\n"
)
LOOKUP_BAD = (
    "        if got == id then\n"
    "            return { min = min, n = n, units = units, median = median, d5 = d5 }\n"
    "        end\n"
    "        if got then\n"
    "            return { min = min, n = n, units = units, median = median, d5 = d5 }\n"
    "        end\n"
    "        pos = e + 1\n"
)

# MC: the memo is keyed by a CONSTANT and never re-validated, so the second scan
# answers the first scan's numbers.
SHARE_OK = [
    ("    local ent = AggMemo[scan]\n    if ent and ent.src == str then return ent end\n",
     "    local ent = AggMemo[\"agg\"]\n    if ent then return ent end\n"),
    ("    AggMemo[scan] = ix\n", "    AggMemo[\"agg\"] = ix\n"),
]

# MD: the sweep keeps every index, including a scan the save has dropped.
SWEEP_OK = "        if not live[k] then AggDrop(k) end"
SWEEP_BAD = "        if false then AggDrop(k) end"

# ME: an unsorted record is not flagged, so the binary search answers it.
ASCEND_OK = "        if not id or (last and id <= last) then clean = false end"
ASCEND_BAD = "        if not id then clean = false end"

MUTANTS = [
    ("MA", "the memo is skipped (every lookup re-parses)", MARKET, [(MEMO_OK, MEMO_BAD)],
     "six rows plus a second draw decode the scan ONCE"),
    ("MB", "a miss answers the block's first record", MARKET, [(LOOKUP_OK, LOOKUP_BAD)],
     "an id the string does not hold is a HOLE, not a hit"),
    ("MC", "every scan shares one index", MARKET, SHARE_OK,
     "a second scan decodes on its own and both points answer"),
    ("MD", "the sweep keeps an index the save dropped", MARKET, [(SWEEP_OK, SWEEP_BAD)],
     "a pruned scan's index is dropped and the live ones stay"),
    ("ME", "an unsorted record is answered by the binary search", MARKET, [(ASCEND_OK, ASCEND_BAD)],
     "a descending (dirty) record still answers, through the linear walk"),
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


def run_node(addon_dir):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/" + SUITE],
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
        if not apply(root, rel, pairs):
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
