#!/usr/bin/env python3
"""mutate-qm231.py -- prove the + ORDER search's hot loop cannot come back.

QM-231 fixed the player's 2026-12-12 report ("the loader shows 'indexing
names...' and it seems to endlessly loop consuming a high amount of CPU"):
`Stamp()` counted every key of Auctionator's ~15k-row price table on every probe,
so a neighbour that was scanning rebuilt the whole snapshot on a loop, and
`Notify()` repainted once per learned name -- a full pool scan ~160 times a
second. Two mutants break exactly one promise each and itemindex.lua must print a
real `FAIL  <check name>` naming it:

  MA  Notify() goes back to firing the list callbacks inline, per learned name
      -- CAUGHT by [12] "500 learned names cost at most 4 repaints"
  MB  Stamp() counts Auctionator's price table again -- CAUGHT by [11] "30 s of
      a MOVING Auctionator table rebuilds nothing"
  MC  Scan() goes back to the pre-QM-231 candidate array (every match pushed,
      then sorted) with the query memo INTACT -- CAUGHT by [13] "and no
      selection sorts a candidate array". The memo answers a repeated query, so
      the suite uses 12 DISTINCT many-match queries over a 15 000-NAME pool;
      without that the memo hides the scan and this mutant survives.

The unmutated tree is scored FIRST: a red baseline refuses to score, because
from a red baseline a survivor and a broken check read the same.

Run:  python3 tools/harness/mutate-qm231.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran, or the pattern is not in the file EXACTLY ONCE.
           An unappliable mutant is a RED, never a skip.
-- anchors: Logic/ItemIndex.lua: Notify, Stamp, Scan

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm231"), "qm231")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

INDEX = "Logic/ItemIndex.lua"
SUITE = "itemindex.lua"

# The coalesced repaint's two opening lines: the dirty flag plus the ONE armed
# paint guard (QM-231).
COALESCED = """    S.dirty = true
    if S.paintDue then return false end"""

# The pre-QM-231 behaviour: every learned name fires the list callbacks inline,
# so 500 names in a burst are 500 repaints (and 500 full pool scans). Wrapped in
# `do ... end` so the `return` ends ITS block and the function still parses --
# a bare return in the middle would be a load error, not a caught mutant.
PER_NAME = """    if S.paintDue then return false end
    S.dirty = false
    do
        local inline = S.ready
        if type(inline) == "table" then
            for i = 1, #inline do
                local fn = inline[i]
                if type(fn) == "function" then pcall(fn) end
            end
        end
        return false
    end"""

# The cheap stamp: counts Facteur already holds, Auctionator deliberately absent.
CHEAP_STAMP = """    return ("chars=%d recipes=%d orders=%d"):format(chars, recipes, orders)"""

# The pre-QM-231 stamp: a full pairs() walk of the neighbour's price table on
# every probe, so a scan in progress rebuilds the snapshot on a loop.
AUCTIONATOR_STAMP = """    local keys = 0
    if I.AucOn() then
        local auc = rawget(_G, "Auctionator")
        local okDb, dbt = pcall(function()
            return type(auc) == "table" and auc.Database or nil
        end)
        local book = okDb and type(dbt) == "table" and rawget(dbt, "db") or nil
        if type(book) == "table" then for _ in pairs(book) do keys = keys + 1 end end
    end
    return ("chars=%d recipes=%d orders=%d ah=%d"):format(chars, recipes, orders, keys)"""

# The top-K selection (QM-231): a bounded page, sorted only after the walk.
SCAN_TOP_K = 'local function Scan(query, want)\n    local page, n = {}, 0\n    for i = 1, #S.order do\n        local id = S.order[i]\n        local name = S.names[id]\n        if name ~= nil then\n            local folded = S.fold[id]\n            if folded == nil then\n                folded = Fold(name)\n                S.fold[id] = folded\n            end\n            local rank = Rank(folded, query)\n            if rank then\n                local item = { id = id, rank = rank, name = name }\n                if n < want then\n                    local at = n + 1\n                    while at > 1 and CompareSel(item, page[at - 1]) do\n                        page[at] = page[at - 1]\n                        at = at - 1\n                    end\n                    page[at] = item\n                    n = n + 1\n                elseif CompareSel(item, page[want]) then\n                    local at = want\n                    while at > 1 and CompareSel(item, page[at - 1]) do\n                        page[at] = page[at - 1]\n                        at = at - 1\n                    end\n                    page[at] = item\n                end\n            end\n        end\n    end\n    -- Ties by units held, then name -- resolved for the RETURNED page only.\n    for i = 1, #page do page[i].held = Held(page[i].id) end\n    if #page > 1 then table.sort(page, Compare) end\n    return page\nend\n'

# The pre-QM-231 selection: every match in a candidate array, sorted whole.
CANDIDATE_ARRAY_SCAN = 'local function Scan(query, want)\n    local cands = {}\n    for i = 1, #S.order do\n        local id = S.order[i]\n        local name = S.names[id]\n        if name ~= nil then\n            local folded = S.fold[id]\n            if folded == nil then\n                folded = Fold(name)\n                S.fold[id] = folded\n            end\n            local rank = Rank(folded, query)\n            if rank then\n                cands[#cands + 1] = { id = id, rank = rank, name = name }\n            end\n        end\n    end\n    table.sort(cands, CompareSel)\n    local page = {}\n    for i = 1, math.min(want, #cands) do page[i] = cands[i] end\n    for i = 1, #page do page[i].held = Held(page[i].id) end\n    if #page > 1 then table.sort(page, Compare) end\n    return page\nend\n'

MUTANTS = [
    ("MA", "Notify fires the list per learned name (no coalescing)",
     INDEX, COALESCED, PER_NAME,
     SUITE, "[12] 500 learned names cost at most 4 repaints"),
    ("MB", "Stamp counts Auctionator's price table again (the rebuild loop)",
     INDEX, CHEAP_STAMP, AUCTIONATOR_STAMP,
     SUITE, "[11] 30 s of a MOVING Auctionator table rebuilds nothing"),
    ("MC", "Scan builds and sorts a candidate array again (memo intact)",
     INDEX, SCAN_TOP_K, CANDIDATE_ARRAY_SCAN,
     SUITE, "[13] ...and no selection sorts a candidate array"),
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


def run_node(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua",
         HARNESS + "/" + suite],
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
    only = set(sys.argv[1:] or [])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)

    # ---- baseline: the unmutated tree must be green, or nothing scores
    root = fresh("baseline-qm231")
    out = run_node(root, SUITE)
    passes, fails, errors = counts(out)
    print("baseline %-12s: %d PASS / %d FAIL" % (SUITE, len(passes), len(fails)))
    if not passes or fails or errors:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        for l in (fails + errors)[:3]:
            print("         " + l[:170])
        return 2

    caught = survived = invalid = total = 0
    for tag, what, fname, old, new, suite, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh(tag)
        target = os.path.join(root, fname)
        if not apply(target, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], fname))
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
