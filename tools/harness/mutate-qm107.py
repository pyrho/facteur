#!/usr/bin/env python3
"""mutate-qm107.py -- prove a random-suffix green is priced off ITS Auctionator row.

QM-107: `Prices.Quote(itemID, link)` asks Auctionator by LINK first (whose dbKeys
are `{"gr:<id>:<suffixLabel>", "<id>"}` on Forever) and keeps the bare id as the
fallback. prices.lua owns the behaviour and must print a real
`FAIL  <check name>` line naming the check below.

  MA  Prices:Compare asks by id only again (the shipped bug)
      -> the "of the Owl" mantle is priced from the plain mantle's row and the
         row vends 23s 94c instead of going to the AH at 65s 99c
         (kills the auction check)
  MB  the link answer stops the walk even when there was no link at all
      -> the fallback dies: no-link callers (a chat link, Scan:Entry) get no
         price at all (kills the no-link fallback check)
  MC  the two keys are AVERAGED instead of one answering
      -> (6599 + 2263) / 2 = 4431: a number that is neither row's price
         (kills the suffix-reason check, which asserts the exact money string)

Run:  python tools/harness/mutate-qm107.py [tag ...]
CAUGHT   = the run printed real `FAIL  ` lines naming EVERY expected check.
SURVIVED = PASS lines and no FAIL naming one of them.
INVALID  = the suite never ran (no PASS/FAIL), or a pattern is not in the file
           EXACTLY ONCE. An unappliable mutant is a RED (the sweep fails on
           invalid > 0), never a skip.
-- anchors: Data/Prices.lua: Prices.Quote, AuctionatorUnit, Prices:Compare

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
MUT = os.path.join(os.environ.get("QM_MUT", REPO + "/scratch/qm-mut-qm107"), "qm107")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

PRICES = "Data/Prices.lua"

COMPARE_LINK = "    local quote = Prices.Quote(entry.itemID, entry.link, \"fair\")"
ID_BLOCK = ("    -- 2. the bare id, through the public v1 API (GetAuctionPrice.lua:1) when the")
LINK_ANSWER = '            price, via, answered = value, "link", true'

AUCTION = "[7] the suffix green is auction, not vendor"
NO_LINK = "[7] without a link the bare id row still prices it (22s 63c)"
SUFFIX_REASON = "[7] the reason names the SUFFIX net 62s 69c and the suffix unit 65s 99c ea"

# (tag, what, [(old, new), ...], needles that must appear in FAIL lines of prices.lua)
MUTANTS = [
    ("MA", "Compare asks Auctionator by id only again (the shipped bug)",
     [(COMPARE_LINK, "    local quote = Prices.Quote(entry.itemID)")],
     (AUCTION,)),
    ("MB", "the link attempt ends the walk even when it had no link to ask with",
     [(ID_BLOCK, "    answered = true\n" + ID_BLOCK)],
     (NO_LINK,)),
    ("MC", "the two keys are averaged instead of one answering",
     [(LINK_ANSWER,
       '            local okId, other = false, nil\n'
       '            if type(db) == "table" and type(rawget(db, "GetPrice")) == "function" then\n'
       '                okId, other = pcall(rawget(db, "GetPrice"), db, tostring(id))\n'
       '            end\n'
       '            if okId and type(other) == "number" and other > 0 then\n'
       '                value = math.floor((value + other) / 2 + 0.5)\n'
       '            end\n'
       + LINK_ANSWER)],
     (SUFFIX_REASON,)),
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
        errors="replace", timeout=900,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = total = 0
    for tag, what, edits, needles in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        failed = [(old, new) for old, new in edits if not apply(root, PRICES, old, new)]
        if failed:
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, failed[0][0][:60], PRICES))
            invalid += 1
            continue
        out = run_node(root, "prices.lua")
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines
                     if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
        named = {needle: [l for l in fails if needle in l] for needle in needles}
        missing = [needle for needle in needles if not named[needle]]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in run_error[:1]:
                print("         " + l[:170])
            invalid += 1
        elif not missing:
            print("CAUGHT   %-3s %s\n         %d PASS / %d FAIL -- %s"
                  % (tag, what, len(passes), len(fails),
                     " | ".join(named[n][0][:110] for n in needles)))
            caught += 1
        else:
            print("SURVIVED %-3s %s\n         %d PASS / %d FAIL (no FAIL naming %s)"
                  % (tag, what, len(passes), len(fails), repr(missing)))
            for l in fails[:2]:
                print("         " + l[:170])
            survived += 1
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
