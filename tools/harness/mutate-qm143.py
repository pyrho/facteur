#!/usr/bin/env python3
"""mutate-qm143.py -- prove the Judge-row normaliser (QM-143) is guarded, not described.

The Post probe and the pre-flight read itemID / count / bag / slot off the ROW's
top level, but a real Judge row keeps them in `row.entry` (`Logic/Judge.lua`:
`{ verdict=, reason=, to=, entry=<bag entry>, ... }`). The player's paste read
`deposit(1)=- deposit(3)=- (no item or location)` with the AH open, and the
pre-flight would have refused every real post with "the item is no longer in the
bags". Every mutant is ONE literal replacement in a copy of src; a check in
tools/harness/posting.lua must print a real `FAIL  <check name>` line.

  MA  P.Context reads itemID / quantity off the row's TOP level again
  MB  RowFields ignores `entry` (the flat shape only -- the shipped bug)
  MC  P.Context's quantity is read off the top level (want = 0 on a real row)
  MD  the location is built from the TOP-level bag/slot, not the entry's
  ME  the no-auction-row fallback invents an id instead of using the scanned item
  MF  `sendCount` (a MAIL quantity) is used as the post quantity

Run:  python tools/harness/mutate-qm143.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: Logic/Posting.lua: RowFields, AuctionRow, Probe, Context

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

REPO = os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster")
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm143"), "qm143")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

POSTING = "Logic/Posting.lua"
SUITE = "posting.lua"

CONTEXT_HEAD = ("    local id, want = RowFields(row)\n"
                "    want = want or 0")
CONTEXT_TOPDOWN = ("    local id = Num(row and (row.itemID or row.id))\n"
                   "    local want = Num(row and (row.qty or row.count))")
ROW_ENTRY = "    local entry = type(row.entry) == \"table\" and row.entry or nil"
ROW_ENTRY_NONE = "    local entry = nil"
CONTEXT_QTY_TOP = ("    local id, want = RowFields(row)\n"
                   "    want = Num(row.qty) or 0")
ROW_BAGSLOT = "    local bag, slot = Num(field(\"bag\")), Num(field(\"slot\"))"
ROW_BAGSLOT_TOP = "    local bag, slot = Num(row.bag), Num(row.slot)"
FALLBACK = ("    for i = 1, #rows do\n"
            "        local e = rows[i]\n"
            "        if type(e) == \"table\" and type(e.entry) == \"table\" then return e, true end\n"
            "    end\n"
            "    return nil")
FALLBACK_INVENTED = ("    for i = 1, #rows do\n"
                     "        local e = rows[i]\n"
                     "        if type(e) == \"table\" then\n"
                     "            return { verdict = \"auction\", entry = { itemID = 2589, count = 1 } }, true\n"
                     "        end\n"
                     "    end\n"
                     "    return nil")
ROW_QTY = "    local qty = Num(field(\"qty\", \"count\"))"
ROW_QTY_SEND = "    local qty = Num(row.sendCount) or Num(field(\"qty\", \"count\"))"

# (tag, what, old, new, screen that must be caught)
MUTANTS = [
    ("MA", "P.Context reads itemID/quantity top-level again", CONTEXT_HEAD,
     CONTEXT_TOPDOWN,
     "[9] Context on a real row: want is the stack count"),
    ("MB", "RowFields ignores `entry` (the shipped bug)", ROW_ENTRY, ROW_ENTRY_NONE,
     "[9] the probe on a REAL Judge row prints real deposit numbers"),
    ("MC", "P.Context quantity read off the top level", CONTEXT_HEAD,
     CONTEXT_QTY_TOP,
     "[9] Context on a real row: want is the stack count"),
    ("MD", "location built from the TOP-level bag/slot", ROW_BAGSLOT,
     ROW_BAGSLOT_TOP,
     "[9] ...and the commodity answer the client gave"),
    ("ME", "the fallback invents an id", FALLBACK, FALLBACK_INVENTED,
     "[9] ...asking with that item's own id, never an invented one"),
    ("MF", "sendCount used as the post quantity", ROW_QTY, ROW_QTY_SEND,
     "[9] Context on a real row: want is the stack count"),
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
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/" + SUITE],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=900,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = total = 0
    for tag, what, old, new, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh(tag)
        if not apply(os.path.join(root, POSTING), old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], POSTING))
            invalid += 1
            continue
        out = run_node(root)
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines
                     if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
        named = [l for l in fails if needle in l]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in run_error[:1]:
                print("         " + l[:170])
            invalid += 1
        elif named:
            print("CAUGHT   %-3s %s\n         %d PASS / %d FAIL -- %s"
                  % (tag, what, len(passes), len(fails), named[0][:140]))
            caught += 1
        else:
            print("SURVIVED %-3s %s\n         %d PASS / %d FAIL (no FAIL naming %r)"
                  % (tag, what, len(passes), len(fails), needle))
            for l in fails[:1]:
                print("         " + l[:170])
            survived += 1
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
