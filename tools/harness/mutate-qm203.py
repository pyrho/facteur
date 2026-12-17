#!/usr/bin/env python3
"""mutate-qm203.py -- prove the STOCK hover's SPLIT (QM-203) is tested.

QM-203 replaced ONE number on the STOCK hover (`hold 33` = bags + bank + mail)
with the three fields it was made of (`bags 32 . bank 1 . mail 0`), because the
surplus mail moves BAG units only and the single number made a correct
behaviour read as a bug. The line may print `?` for a field the API did not
answer, but never a number it did not read, and it must cost ONE
GetInventoryInfoByItemID call per hovered item (the answer already carries
every character) -- not one per toon.

Each mutant is a literal replacement in a copy of src; its suite must print a
real `FAIL  <check name>` line naming the check below. THE BASELINE RUNS FIRST:
a red baseline refuses to score, because from there a survivor and a broken
check are the same reading.

  QA  the three fields are summed back into one number ("hold") ->
      "[14] ...so Brinwen's line is the split, in the page's own DOT style"
  QB  a field the API did NOT answer prints 0 instead of `?` ->
      "[14] an unanswered field prints `?` for that field ONLY (Amelia: mail)"
  QC  the answer is re-asked for every character (no cache) ->
      "[14] ONE GetInventoryInfoByItemID call answers the whole hover"
  QD  an answer with no `characters` table still prints a split instead of
      falling back to today's line ->
      "[14] no answer at all falls back to today's line byte for byte"
  QE  the bank alt's line loses its single `hold N` ->
      "[14] the bank alt's line keeps its single `hold N`"

Run:  python3 tools/harness/mutate-qm203.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or a pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: UI/Stock.lua: Answer, Split, Show, Sum, WhoLines
-- suite:   stockux.lua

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm203"), "qm203")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES",
                           os.path.expanduser("~/.local/facteur-tooling/node_modules"))

STOCK = "UI/Stock.lua"

# QA: the split collapses back into the one number this card removed.
SPLIT_OK = """        if parts then
            text = text .. " bags " .. Show(parts.bags)
                .. " " .. DOT .. " bank " .. Show(parts.bank)
                .. " " .. DOT .. " mail " .. Show(parts.mail)
        else"""
SPLIT_BAD = """        if parts then
            text = text .. " hold " .. tostring((parts.bags or 0) + (parts.bank or 0)
                + (parts.mail or 0))
        else"""

# QB: an unanswered field becomes a fabricated 0.
SHOW_OK = "local function Show(part) return part ~= nil and tostring(part) or \"?\" end"
SHOW_BAD = "local function Show(part) return tostring(part or 0) end"

# QC: the cache goes, and every character asks again.
CACHE_OK = "    local cached = ANSWERS[id]\n"
CACHE_BAD = "    local cached = nil\n"
ASK_OK = "            local parts = Split(answer, name)\n"
ASK_BAD = "            local parts = Split(Answer(id), name)\n"

# QD: "not an answer" starts answering a split of zeroes.
SHAPE_OK = "    if type(info) ~= \"table\" or type(info.characters) ~= \"table\" then return nil end"
SHAPE_BAD = "    if type(info) ~= \"table\" or type(info.characters) ~= \"table\" then return { bags = 0, bank = 0, mail = 0 } end"

# QE: the bank alt's line stops being today's `hold N`.
BANK_OK = "            line(bank, nil, held, UI.Floor(bank, id), true)\n"
BANK_BAD = "            line(bank, parts, held, UI.Floor(bank, id), true)\n"

MUTANTS = [
    ("QA", "the three fields are summed back into one number",
     STOCK, [(SPLIT_OK, SPLIT_BAD)], "stockux.lua",
     "[14] ...so Brinwen's line is the split, in the page's own DOT style"),
    ("QB", "an unanswered field prints 0 instead of `?`",
     STOCK, [(SHOW_OK, SHOW_BAD)], "stockux.lua",
     "[14] an unanswered field prints `?` for that field ONLY (Amelia: mail)"),
    ("QC", "the answer is re-asked for every character",
     STOCK, [(CACHE_OK, CACHE_BAD), (ASK_OK, ASK_BAD)], "stockux.lua",
     "[14] ONE GetInventoryInfoByItemID call answers the whole hover"),
    ("QD", "a shape with no `characters` table prints a split of zeroes",
     STOCK, [(SHAPE_OK, SHAPE_BAD)], "stockux.lua",
     "[14] no answer at all falls back to today's line byte for byte"),
    ("QE", "the bank alt's line loses its single `hold N`",
     STOCK, [(BANK_OK, BANK_BAD)], "stockux.lua",
     "[14] the bank alt's line keeps its single `hold N`"),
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
    passes, fails, errors = counts(run_node(root, "stockux.lua"))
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
