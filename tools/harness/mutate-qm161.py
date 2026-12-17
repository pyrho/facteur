#!/usr/bin/env python3
"""mutate-qm161.py -- prove the + ORDER search's candidate set covers every name
the index knows (QM-161: the AH name pool is ON by default).

QM-161 turns `itemindex_auc` ON (its off-switch is now an explicit `false`), makes
the box's first keystroke build the index while the answer grows from the partial
snapshot, and gives the empty state an honest count of the names the index knows.
Each mutant is ONE literal replacement in a copy of src; either itemindex.lua or
orders.lua must print a real `FAIL  <check name>` line naming the check below.

  MA  the build reads only the bags pool again (the AH names are gone)
  MB  a hit the ah pool alone produced is filtered out of Search
  MC  the empty state claims a match instead of saying there is none
  MD  the empty state quotes the indexed ID count, not the known NAMES
  ME  Search does not build the index (typing leaves built=no)
  MF  an ah-only hit outranks the bag row that matches the same query

QM-231 rewrote Search into the plain `Scan` loop (a bounded top-K insert; the
candidate array, `Rank(Fold(name))` and its `S.names` head are gone). MB and MF
re-aim at Scan's own head/`Rank` line; the filter and the rank-0 promotion are
the same defects, and both expected FAILs are unchanged. QM-231 also gave the
empty state a second sentence ("... · AH: N items scanned by Auctionator"), so
MC mutates the branch the fixture actually reaches.

Run:  python tools/harness/mutate-qm161.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran, or it stopped before its own end-of-suite
           summary (a truncated run -- mutguard.py), or the pattern is not in
           the file EXACTLY ONCE. An unappliable mutant is a RED (the sweep
           fails on invalid > 0), never a skip.
-- anchors: Logic/ItemIndex.lua: Build, Search
-- anchors: UI/Orders.lua: SearchRepaint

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm161"), "qm161")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

INDEX = "Logic/ItemIndex.lua"
ORDERS = "UI/Orders.lua"

# the four pool reads, in Build's own order
POOL_READS = ("    read(\"bags\", BagSet)\n"
              "    read(\"recipe\", RecipeSet)\n"
              "    read(\"order\", OrderSet)\n"
              "    read(\"ah\", AucSet)")
# Scan's loop head (QM-231: the candidate array is gone, this is the top-K scan)
SEARCH_HEAD = ("        local name = S.names[id]\n"
               "        if name ~= nil then\n"
               "            local folded = S.fold[id]")
# Scan's rank line, where MF promotes an ah-only hit
SEARCH_RANK = ("            local rank = Rank(folded, query)\n"
               "            if rank then")
# Search's lazy door (Resolve has its own Ensure(false), so the block is the anchor)
SEARCH_LAZY = ("    if #fq < Q.minChars then return {} end\n"
               "    Ensure(false)\n"
               "    local want = math.floor(tonumber(limit) or Q.limit)")
# SearchRepaint's no-match sentence -- QM-231: the branch the fixture reaches
# (4 priced AH keys are scanned, so ahPool > 0) names the AH pool too.
EMPTY_TEXT = ("            emptyText = (\"no match for \\\"%s\\\" in %d known names \\194\\183 AH: %d items scanned by Auctionator\")\n"
              "                :format(query, known, ahPool)")
EMPTY_COUNT = "                known = tonumber(st.known) or 0"

# (tag, what, file, old, new, suite, needle that must appear in a FAIL line)
MUTANTS = [
    ("MA", "the build reads only the bags pool again", INDEX, POOL_READS,
     '    read("bags", BagSet)',
     "itemindex.lua", "[10] (a) a name ONLY the ah pool knows is found by the + ORDER search"),
    ("MB", "a hit the ah pool alone produced is filtered out", INDEX, SEARCH_HEAD,
     ('        local rec = S.ids[id]\n'
      '        local name = S.names[id]\n'
      '        if rec and rec.ah and not rec.bags then name = nil end\n'
      '        if name ~= nil then\n'
      '            local folded = S.fold[id]'),
     "itemindex.lua", "[10] (a) a name ONLY the ah pool knows is found by the + ORDER search"),
    ("MC", "the empty state claims a match", ORDERS, EMPTY_TEXT,
     '            emptyText = ("all %d known names match \\"%s\\""):format(known, query)   -- MUTANT MC',
     "orders.lua", "[20k] (d) ...and the no-match row IS that sentence, verbatim"),
    ("MD", "the empty state quotes the indexed ids, not the known names", ORDERS, EMPTY_COUNT,
     "                known = tonumber(st.indexed) or 0",
     "orders.lua", "[20k] (d) ...and the no-match row IS that sentence, verbatim"),
    ("ME", "Search does not build the index (typing leaves built=no)", INDEX, SEARCH_LAZY,
     ('    if #fq < Q.minChars then return {} end\n'
      '    local want = math.floor(tonumber(limit) or Q.limit)'),
     "itemindex.lua", "[10] (c) typing builds the index (built=no -> yes on the first Search)"),
    # (b) is a no-regression pin: it needs an ah-only name that MATCHES the bag
    # query, or the "bag row still ranks first" assertion cannot fail. This
    # mutant promotes exactly that row (the fixture's 9803 "Linen Scrap Bundle").
    ("MF", "an ah-only hit outranks the bag row that matches the same query", INDEX, SEARCH_RANK,
     ('            local rank = Rank(folded, query)\n'
      '            local grec = S.ids[id]\n'
      '            if rank and grec and grec.ah and not grec.bags then rank = 0 end\n'
      '            if rank then'),
     "itemindex.lua", "[10] (b) with the ah pool ON a bag name still ranks first"),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


def apply(root, rel, old, new):
    """Replace `old` by `new` ONCE; False when `old` is not there exactly once."""
    path = os.path.join(root, rel)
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
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/" + suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=1800,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = total = 0
    for tag, what, rel, old, new, suite, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, rel, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once" % (tag, old[:60], rel))
            invalid += 1
            continue
        out = run_node(root, suite)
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
            if fails:
                print("         " + fails[0][:170])
            survived += 1
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
