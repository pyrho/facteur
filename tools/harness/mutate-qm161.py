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

Run:  python tools/harness/mutate-qm161.py [tag ...]
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED (the sweep fails on
           invalid > 0), never a skip.
-- anchors: Logic/ItemIndex.lua: Build, Search
-- anchors: UI/Orders.lua: SearchRepaint
"""
import os
import shutil
import subprocess
import sys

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
# Search's candidate loop head
SEARCH_HEAD = ("        local name = S.names[id]\n"
               "        if name then\n"
               "            local rank = Rank(Fold(name), fq)")
# Search's lazy door (Resolve has its own Ensure(false), so the block is the anchor)
SEARCH_LAZY = ("    if #fq < Q.minChars then return {} end\n"
               "    Ensure(false)\n"
               "    local want = math.floor(tonumber(limit) or Q.limit)")
# SearchRepaint's no-match sentence
EMPTY_TEXT = ("            emptyText = (\"no match for \\\"%s\\\" in %d known names - paste a link or an id\")\n"
              "                :format(query, known)")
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
      '        if name then\n'
      '            local rank = Rank(Fold(name), fq)'),
     "itemindex.lua", "[10] (a) a name ONLY the ah pool knows is found by the + ORDER search"),
    ("MC", "the empty state claims a match", ORDERS, EMPTY_TEXT,
     '            emptyText = ("all %d known names match \\"%s\\""):format(known, query)',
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
    ("MF", "an ah-only hit outranks the bag row that matches the same query", INDEX, SEARCH_HEAD,
     ('        local name = S.names[id]\n'
      '        if name then\n'
      '            local rank = Rank(Fold(name), fq)\n'
      '            local grec = S.ids[id]\n'
      '            if rank and grec and grec.ah and not grec.bags then rank = 0 end'),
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
    return proc.stdout + proc.stderr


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
