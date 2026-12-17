#!/usr/bin/env python3
"""mutate-qm237.py -- prove the bank panel's STORE-only-when-empty rule (QM-237) is tested.

QM-237 (the player, 2026-12-12): "'IN BANK' is not useful, the bank is opened I
can see what's in it." RETRIEVE keeps the DEMAND rows only -- the staged kind
(bank stock the player judged `bank`, offered back with a one-stack take) is
deleted, and the section is not drawn at all while it is empty.

Two defects the card names, each with the pin that must catch it. THE BASELINE
RUNS FIRST: a red baseline refuses to score, because from there a survivor and a
broken check are the same reading.

  MA  a staged row is REINTRODUCED for a `bank`-judged bank item (the deleted
      kind comes back through Collect)
      -> "[22] RETRIEVE is ABSENT: the section list is STORE alone"
  MB  the empty section is DRAWN anyway (`RETRIEVE (0)` header, no placeholder)
      -> "[22] RETRIEVE is ABSENT: the section list is STORE alone"

Run:  python3 tools/harness/mutate-qm237.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or a pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: UI/Bank.lua: Bank.Collect, Bank.Draw
-- suite:   bankpanel.lua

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm237"), "qm237")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES",
                           os.path.expanduser("~/.local/facteur-tooling/node_modules"))

BANK = "UI/Bank.lua"

# MA: the staged kind comes back -- every `bank`-judged thing in the bank is
# offered as a row again, which is exactly what the player said earns nothing.
COLLECT_OK = ('    local held = Bank.Held()\n'
              '    return store, CollectTake(held)\n')
COLLECT_BAD = ('    local held = Bank.Held()\n'
               '    local retrieve = CollectTake(held)\n'
               '    for _, s in ipairs(held) do   -- MUTANT MA: the staged row is back\n'
               '        local e = EntryFor(s.itemID, s.link, s.count, s.bag, s.slot, s.bound)\n'
               '        if VerdictOf(e) == "bank" then\n'
               '            retrieve[#retrieve + 1] = { itemID = s.itemID, entry = e,\n'
               '                kind = "retrieve", name = ItemName(s.itemID, s.link),\n'
               '                reason = "You set this", stacks = 1, total = s.count,\n'
               '                bag = s.bag, slot = s.slot }\n'
               '        end\n'
               '    end\n'
               '    return store, retrieve\n')

# MB: the empty section is drawn anyway -- the header (and its `(0)`) is what the
# card says must not be there.
SECTION_OK = ('    if #retrieve > 0 then\n'
              '        y = y + GROUP_GAP\n'
              '        DrawGroup(retrHead, "RETRIEVE", nil, retrieve, nil)\n'
              '    else\n'
              '        retrHead:SetText("")\n'
              '        retrHead:Hide()\n'
              '    end\n')
SECTION_BAD = ('    -- MUTANT MB: the section is drawn even when it is empty\n'
               '    y = y + GROUP_GAP\n'
               '    DrawGroup(retrHead, "RETRIEVE", nil, retrieve, nil)\n')

MUTANTS = [
    ("MA", "a staged row reintroduced for a `bank`-judged bank item", [(COLLECT_OK, COLLECT_BAD)],
     "[22] RETRIEVE is ABSENT: the section list is STORE alone"),
    ("MB", "the empty section drawn anyway (`RETRIEVE (0)` header)", [(SECTION_OK, SECTION_BAD)],
     "[22] RETRIEVE is ABSENT: the section list is STORE alone"),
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
    passes, fails, errors = counts(run_node(root, "bankpanel.lua"))
    print("baseline: %d PASS / %d FAIL" % (len(passes), len(fails)))
    if not passes or fails or errors:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        for l in (fails + errors)[:3]:
            print("         " + l[:170])
        return 2

    caught = survived = invalid = total = 0
    for tag, what, pairs, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, BANK, pairs):
            print("INVALID  %-3s APPLY FAILED: %s (not in %s exactly once)" % (tag, what, BANK))
            invalid += 1
            continue
        out = run_node(root, "bankpanel.lua")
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
