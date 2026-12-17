#!/usr/bin/env python3
"""mutate-qm124.py -- prove the "Auctionator is the ONLY price source" checks.

QM-124, Data/Prices.lua + Logic/Judge.lua: Crafter's Journal is gone. The price
of an item is Auctionator's, asked by LINK first (QM-107's suffix-aware path)
with the bare id as the fallback; a missing addon and an unscanned item are two
different sentences; 0 is not a price; /fac debug reports the pass's coverage.

  MA  fallback-to-cj      Quote falls back to a Crafter's Journal table when
                          Auctionator has nothing (the guardrail must see it)
  MB  cj-wins-again       Quote parses CJ's packed scan FIRST, so its number
                          beats Auctionator's (the QM-041 priority, back)
  MC  id-key-only         the link-first walk is dropped: the suffix item is
                          priced off the PLAIN item's row (the QM-107 bug)
  MD  zero-is-a-price     a seeded 0 slot is accepted as a price
  ME  tally-per-read      the tally is appended per READ instead of per item,
                          so one item quoted twice reads as two items
  MF  link-throw-wins     the link reader loses its pcall, so a throwing
                          Auctionator propagates out of the price lookup

Run:  python tools/harness/mutate-qm124.py
CAUGHT   = the run printed a real `FAIL  ` line naming the expected check.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the suite never ran (no PASS/FAIL), or the pattern was gone.
Exit 0 only when every mutant is CAUGHT (caught == 6, survived == 0, invalid == 0).

-- anchors: Data/Prices.lua: Quote, AuctionatorUnit, Status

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


def winpath(p):
    """A native exe cannot open an MSYS /c/... path (the sweep exports QM_MUT
    as one): convert a leading /x/ to X:/ before any node/bash hand-off."""
    p = str(p)
    if len(p) >= 3 and p[0] == "/" and p[2] == "/":
        return p[1].upper() + ":" + p[2:]
    return p


REPO = winpath(os.environ.get("QM_REPO", "C:/Users/black/wow-addons/quartermaster"))
HARNESS = winpath(os.environ.get("QM_HARNESS", REPO + "/tools/harness"))
SRC = winpath(os.environ.get("QM_SRC", REPO + "/src/Facteur"))
MUT = winpath(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm124"))
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

PRICES = "Data/Prices.lua"
SUITE = "prices.lua"

# The exact lines each mutant replaces. apply() refuses unless the old text
# occurs exactly once, so a rewrite that moves the code reads INVALID, never a
# silent pass.
QUOTE_CALL = "    local unit, age, via = AuctionatorUnit(id, link)\n"
QUOTE_MISS = ('    tally[id] = "none"\n    viaTally[id] = nil\n'
              '    kindTally[id] = nil\n    return nil\n')
ZERO_GUARD = "    if not answered or not Worth(price) then return nil end\n"
LINK_CALL = "        local ok, value = pcall(byLink, AUC_CALLER, link)\n"
AUC_TALLY = '        tally[id] = "Auctionator"\n        viaTally[id] = via\n'

# MA: after Auctionator says nothing, read a Crafter's Journal table. No fixture
# seeds it, so the SOURCE GUARDRAIL is the check that must catch it -- that is
# exactly what the guardrail exists for.
CJ_FALLBACK = (
    '    local cjdb = rawget(_G, "CraftersJournalDB")   -- MUTANT MA\n'
    '    if type(cjdb) == "table" and type(cjdb.prices) == "table" then\n'
    "        local fallback = cjdb.prices[id]\n"
    "        if type(fallback) == \"number\" then\n"
    '            tally[id] = "Auctionator"\n'
    '            return { unit = fallback, source = "Auctionator" }\n'
    "        end\n"
    "    end\n"
    + QUOTE_MISS
)

# MB: the QM-041 priority, restored -- CJ's packed scan is parsed first and its
# number wins. The block [1] world carries a 20g listing for the same item.
CJ_FIRST = (
    '    local cjdb = rawget(_G, "CraftersJournalDB")   -- MUTANT MB\n'
    "    if type(cjdb) == \"table\" and type(cjdb.track) == \"table\" then\n"
    "        for _, rec in pairs(cjdb.track) do\n"
    "            if type(rec) == \"table\" and type(rec.packed) == \"string\" then\n"
    '                for itemID, count, buyout in rec.packed:gmatch(";(%d+):(%d+):(%d+)") do\n'
    "                    if tonumber(itemID) == id and tonumber(count) > 0 then\n"
    '                        tally[id] = "Auctionator"\n'
    "                        return { unit = math.floor(tonumber(buyout) / tonumber(count) + 0.5),\n"
    '                            source = "Auctionator" }\n'
    "                    end\n"
    "                end\n"
    "            end\n"
    "        end\n"
    "    end\n"
    + QUOTE_CALL
)

# (tag, [(file, old, new), ...], [(suite, needle-that-must-appear-in-a-FAIL), ...])
MUTANTS = [
    ("MA-fallback-to-cj", [
        (PRICES, QUOTE_MISS, CJ_FALLBACK),
    ], [(SUITE, "[8] no built file reads")]),
    ("MB-cj-wins-again", [
        (PRICES, QUOTE_CALL, CJ_FIRST),
    ], [(SUITE, "[1] the value is Auctionator's number")]),
    ("MC-id-key-only", [
        (PRICES, QUOTE_CALL,
         "    local unit, age, via = AuctionatorUnit(id, nil)   -- MUTANT MC: the link is dropped\n"),
    ], [(SUITE, "[7] the reason names the SUFFIX net")]),
    ("MD-zero-is-a-price", [
        (PRICES, ZERO_GUARD,
         "    if not answered then return nil end   -- MUTANT MD: 0 is a price\n"),
    ], [(SUITE, "[4] GetPrice returning 0 is not a price")]),
    ("ME-tally-per-read", [
        (PRICES, AUC_TALLY,
         '        tally[#tally + 1] = "Auctionator"   -- MUTANT ME: per READ, not per item\n'
         "        viaTally[id] = via\n"),
    ], [(SUITE, "[6] seen = the distinct items asked")]),
    ("MF-link-throw-wins", [
        (PRICES, LINK_CALL,
         "        local ok, value = true, byLink(AUC_CALLER, link)   -- MUTANT MF: no pcall\n"),
    ], [(SUITE, "[7] a link reader that throws falls through to the id")]),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, dst + "/src")
    return dst + "/src"


def apply(root, rel, old, new):
    path = os.path.join(root, rel)
    with open(path, encoding="utf-8") as fh:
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
        errors="replace", timeout=900,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def main():
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = 0
    for tag, edits, guards in MUTANTS:
        root = fresh_copy(tag)
        applied = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("INVALID  %-34s pattern gone from %s" % (tag, rel))
                applied = False
                break
        if not applied:
            invalid += 1
            continue
        for suite, needle in guards:
            out = run_node(root, suite)
            lines = out.splitlines()
            passes = [l for l in lines if l.startswith("PASS")]
            fails = [l for l in lines if l.startswith("FAIL")]
            run_error = [l for l in lines
                         if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
            named = [l for l in fails if needle in l]
            if not passes and not fails:
                print("INVALID  %-34s %-14s suite did not run" % (tag, suite))
                for l in run_error[:1]:
                    print("         " + l[:170])
                invalid += 1
            elif named:
                print("CAUGHT   %-34s %-14s %d PASS / %d FAIL -- %s"
                      % (tag, suite, len(passes), len(fails), named[0][:110]))
                caught += 1
            else:
                print("SURVIVED %-34s %-14s %d PASS / %d FAIL (no FAIL naming %r)"
                      % (tag, suite, len(passes), len(fails), needle))
                if fails:
                    print("         " + fails[0][:170])
                survived += 1
    total = len(MUTANTS)
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (caught == total and survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
