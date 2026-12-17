#!/usr/bin/env python3
"""mutate-qm188.py -- prove the STOCK row's hover detail (QM-188) is tested.

QM-188 gives each STOCK row a mouse-over carrying MORE about two things:
  * the FULL timing sentence -- the chip's label, the two Midas numbers it read
    and the rule behind them (UI.DISCOUNT / UI.PREMIUM, printed from the named
    constants), or `no data` with the reason (no Midas pair, or which half is
    missing). There is still NO Auctionator fallback: a chip is Midas's opinion
    or nothing.
  * one line per character for THAT item -- what he holds (`Held`), his OWN
    STOCKS floor (`UI.Floor`), the pass's `needs` for the short toons (Judge's
    own roster, never re-derived), the selected toon marked and the bank alt
    labelled. `?` is "Syndicator cannot say" and is NEVER 0.

Each mutant is a literal replacement in a copy of src; its suite must print a
real `FAIL  <check name>` line naming the check below. THE BASELINE RUNS FIRST:
a red baseline refuses to score, because from there a survivor and a broken
check are the same reading.

  QA  the timing line invents an Auctionator fallback when Midas is silent (a
      different source's price wearing Midas's badge) -> "[5] the hover says
      `no Midas price`, never an Auctionator number"                    (stockux.lua)
  QB  an unreadable holding prints 0 instead of `?` -> "[12] ...and every
      character's line says `hold ?`, never `hold 0`"                   (stockux.lua)
  QC  the row loses its OnClick editor path (the hover replaced the click) ->
      "[3] clicking his item's row opens the editor"                    (stockux.lua)

Run:  python3 tools/harness/mutate-qm188.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or a pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED, never a skip.
-- anchors: UI/Stock.lua: Rows, WhoLines, MakeRow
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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm188"), "qm188")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES",
                           os.path.expanduser("~/.local/facteur-tooling/node_modules"))

STOCK = "UI/Stock.lua"

# QA: when Midas answers nothing the chip backfills from ns.Prices.Quote -- the
# Auctionator number wearing Midas's badge.
MK_OK = "        local mk = UI.Market(id) or {}\n"
MK_BAD = (
    "        local mk = UI.Market(id)\n"
    "        if not mk and ns.Prices and type(ns.Prices.Quote) == \"function\" then\n"
    "            local q = ns.Prices.Quote(id)\n"
    "            if type(q) == \"table\" and tonumber(q.unit) then\n"
    "                mk = { fair = q.unit, current = q.unit }\n"
    "            end\n"
    "        end\n"
    "        mk = mk or {}\n"
)

# QB: an unreadable holding becomes a fabricated 0. QM-203 moved the printed
# middle to the split, so the `hold <n|?>` fallback (the API could not answer at
# all) is where this card's `?` now lives -- same check, same suite.
HELD_OK = "            text = text .. \" hold \" .. (held ~= nil and tostring(held) or \"?\")\n"
HELD_BAD = "            text = text .. \" hold \" .. tostring(held or 0)\n"

# QC: the row keeps the hover but loses the click.
CLICK_OK = "    row:SetScript(\"OnClick\", function(self) UI.EditOpen({ id = self.__id, name = self.__name }) end)\n"
CLICK_BAD = "    row:SetScript(\"OnClick\", function() end)\n"

MUTANTS = [
    ("QA", "the timing line invents an Auctionator fallback",
     STOCK, [(MK_OK, MK_BAD)], "stockux.lua",
     "the hover says `no Midas price`, never an Auctionator number"),
    ("QB", "an unreadable holding prints 0",
     STOCK, [(HELD_OK, HELD_BAD)], "stockux.lua",
     "every character's line says `hold ?`, never `hold 0`"),
    ("QC", "the row loses its OnClick editor path",
     STOCK, [(CLICK_OK, CLICK_BAD)], "stockux.lua",
     "clicking his item's row opens the editor"),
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
