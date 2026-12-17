#!/usr/bin/env python3
"""mutate-qm175.py -- prove the own-auction log STAYS retired.

QM-175 retired Facteur's own-auction log: Midas keeps the ledger (read from
auction mail) and answers `GetTradeStats`, so a second copy of the same record
is scope creep. Two things must stay true, and each mutant breaks one:

  P1  M.PurgeRetired stops clearing the log's rows -- a save written before the
      retirement then carries `market.posts` / `market.postsBytes` forever
      -> must FAIL market.lua ([15] a pre-retirement save loses the log's rows)
  P2  the /fac debug `posts:` section goes back to describing a log that is not
      there instead of pointing at Midas
      -> must FAIL debug.lua  ([1] the posts section is ONE line: retired ...)

Each mutant is ONE literal replacement in a copy of src; the mutant's own suite
must print a real `FAIL  <check name>` line naming the check below. The
baseline is run FIRST: a red baseline refuses to score, because from there a
survivor and a broken check are the same reading.

Run:  python3 tools/harness/mutate-qm175.py [P1 P2]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Market.lua: PurgeRetired
-- anchors: Logic/Debug.lua: PostsLine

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
HARNESS = os.environ.get("QM_HARNESS", os.path.join(REPO, "tools", "harness"))
SRC = os.environ.get("QM_SRC", os.path.join(REPO, "src", "Facteur"))
MUT = os.path.join(os.environ.get("QM_MUT", os.path.join(REPO, "scratch", "qm-mut-qm175")), "qm175")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES",
                           os.path.join(os.path.expanduser("~"), ".local", "facteur-tooling",
                                        "node_modules"))

MARKET = "Logic/Market.lua"
DEBUG = "Logic/Debug.lua"

# P1: the purge keeps the rows it was written to drop.
PURGE_BODY = ("    local had = m.posts ~= nil or m.postsBytes ~= nil\n"
              "    m.posts, m.postsBytes = nil, nil\n")
PURGE_KEEPS = ("    local had = m.posts ~= nil or m.postsBytes ~= nil   -- MUTANT P1: rows stay\n")
# P2: the debug section describes the retired log again.
POSTS_LINE = '    return { "retired - see Midas (/midas trades)" }'
POSTS_OLD = '    return { "the own-auction log, records and outcomes" }   -- MUTANT P2'

# (tag, what, file, suite, old, new, needle-that-must-appear-in-a-FAIL)
MUTANTS = [
    ("P1", "the retired log's rows stay in the saved table",
     MARKET, "market.lua", PURGE_BODY, PURGE_KEEPS,
     "[15] a pre-retirement save loses the log's rows on load"),
    ("P2", "the /fac debug posts section stops pointing at Midas",
     DEBUG, "debug.lua", POSTS_LINE, POSTS_OLD,
     "[1] the posts section is ONE line: retired - see Midas (/midas trades)"),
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


def run_node(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, os.path.join(HARNESS, "run.js"), addon_dir,
         os.path.join(HARNESS, "harness.lua"), os.path.join(HARNESS, suite)],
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
    # Two suites, so the baseline covers both files the mutants touch.
    for suite in ("market.lua", "debug.lua"):
        root = fresh("baseline-" + suite)
        out = run_node(root, suite)
        passes, fails, errors = counts(out)
        print("baseline %-11s %d PASS / %d FAIL" % (suite, len(passes), len(fails)))
        if not passes or fails or errors:
            print("BASELINE IS NOT GREEN -- refusing to score mutants")
            for l in (fails + errors)[:3]:
                print("         " + l[:170])
            return 2

    caught = survived = invalid = total = 0
    for tag, what, rel, suite, old, new, needle in MUTANTS:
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
        out = run_node(root, suite)
        passes, fails, errors = counts(out)
        named = [l for l in fails if needle in l]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in errors[:1]:
                print("         " + l[:170])
            invalid += 1
        elif named:
            print("CAUGHT   %-3s %s\n         %s %d PASS / %d FAIL -- %s"
                  % (tag, what, suite, len(passes), len(fails), named[0][:140]))
            caught += 1
        else:
            print("SURVIVED %-3s %s\n         %s %d PASS / %d FAIL (no FAIL naming %r)"
                  % (tag, what, suite, len(passes), len(fails), needle))
            if fails:
                print("         " + fails[0][:170])
            survived += 1
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
