#!/usr/bin/env python3
"""mutate-qm173.py -- prove the one-way Midas history import (QM-173) is tested.

Facteur's recorder is retired by QM-174, but its stored scans are the player's
own record and Midas is the permanent archive. Midas/API.lua exposes exactly one
door for foreign history: MidasAPI.RegisterImportSource(def), the contract of
Midas/Import.lua (name, Available, Ready, Fingerprint, Keys, Rows; rows are
{ [day] = { low, qty } }, merged low = MIN / qty = MAX). The import is ONE-WAY:
Facteur never reads Midas's store back.

Each mutant is a literal replacement in a copy of src; its suite must print a
real `FAIL  <check name>` line naming the check below. THE BASELINE RUNS FIRST:
a red baseline refuses to score, because from there a survivor and a broken
check are the same reading.

  MA  a row's low is the scan's MEDIAN instead of its min
      -> "[21] (c) Rows carry low=min, qty=units on Midas's own day index"
  MB  the source claims to be registered although Midas is ABSENT
      -> "[21] (d) Midas absent -> no register, no error"
  MC  the fingerprint is a fresh value per call, so Midas can never skip a
      pointless re-import
      -> "[21] (e) the fingerprint is stable across calls when storage is unchanged"
  MD  Keys offers only the first item, so a stored item is never imported
      -> "[21] (b) Keys covers every id in the stored scans (3 scans, 2 items)"

Run:  python3 tools/harness/mutate-qm173.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or a pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Market.lua: ImportBuild, ImportView, ImportDef, RegisterMidasImport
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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm173"), "qm173")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES",
                           os.path.expanduser("~/.local/facteur-tooling/node_modules"))

MARKET = "Logic/Market.lua"

# MA: low = the 5th agg field (median) instead of the 2nd (min).
LOW_OK = (
    "                    local min, units = rest:match(\"^(%-?%d+):%d+:(%d+):\")\n"
    "                    local id, low = tonumber(idStr), tonumber(min)\n"
)
LOW_BAD = (
    "                    local min, units, median = rest:match(\"^(%-?%d+):%d+:(%d+):(%-?%d+):\")\n"
    "                    local id, low = tonumber(idStr), tonumber(median)\n"
)

# MB: with no MidasAPI the source still says it registered -- Midas's driver is
# told a source exists that it never received.
ABSENT_OK = (
    "    if type(api) ~= \"table\" or type(api.RegisterImportSource) ~= \"function\" then\n"
    "        importState.err = \"MidasAPI absent\"\n"
    "        return false, importState.err\n"
    "    end\n"
)
ABSENT_BAD = (
    "    if type(api) ~= \"table\" or type(api.RegisterImportSource) ~= \"function\" then\n"
    "        importState.registered = true\n"
    "        return true\n"
    "    end\n"
)

# MC: the fingerprint changes every call, so Midas's fp early-out never fires.
FP_OK = "    return { scans = scans, fp = (\"%d:%d:%d\"):format(#scans, newest, bytes) }"
FP_BAD = "    return { scans = scans, fp = tostring({}) }"

# MD: Keys offers only the first key; every other stored item is left behind.
KEYS_OK = "            return (ok and dec.keys) or {}"
KEYS_BAD = "            return (ok and { dec.keys[1] }) or {}"

MUTANTS = [
    ("MA", "a row's low is the scan's median instead of its min",
     MARKET, [(LOW_OK, LOW_BAD)], "market.lua",
     "[21] (c) Rows carry low=min, qty=units on Midas's own day index"),
    ("MB", "the source claims to be registered although Midas is absent",
     MARKET, [(ABSENT_OK, ABSENT_BAD)], "market.lua",
     "[21] (d) Midas absent -> no register, no error"),
    ("MC", "the fingerprint is fresh per call, so Midas cannot skip a re-import",
     MARKET, [(FP_OK, FP_BAD)], "market.lua",
     "[21] (e) the fingerprint is stable across calls when storage is unchanged"),
    ("MD", "Keys offers only the first item, so a stored item is never imported",
     MARKET, [(KEYS_OK, KEYS_BAD)], "market.lua",
     "[21] (b) Keys covers every id in the stored scans (3 scans, 2 items)"),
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
    passes, fails, errors = counts(run_node(root, "market.lua"))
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
