#!/usr/bin/env python3
"""mutate-qm041.py -- prove the QM-041 checks are not vacuous.

-- anchors: Data/Prices.lua: TriedText
-- anchors: Logic/Judge.lua: Judge

QM-041 (Auctionator as a FALLBACK price source):
  * CJ wins whenever it has the item; Auctionator answers only when CJ has not;
  * the access path is the public v1 API first, Database:GetPrice second, both
    pcall-guarded; 0 / a string / nil are not prices;
  * an Auctionator price older than 7 days says its age;
  * the "no AH price" reason names the two sources QM asked.

Each mutant copies src/Facteur into scratch/qm-mut/qm041-<n>, changes ONE
thing, and runs prices.lua (the suite that owns the promise). CAUGHT needs a
real ``FAIL`` line naming the expected check; 0 PASS / 0 FAIL is
SUITE-DID-NOT-RUN, a pattern that no longer exists is INVALID, and a suite that
ends in ``RUN error`` is RUN-ERROR -- never "caught".

    python3 tools/harness/mutate-qm041.py [--keep]
"""
import os
import shutil
import subprocess
import sys

REPO = r"C:\Users\black\wow-addons\quartermaster"
SRC = os.path.join(REPO, "src", "Facteur")
HARNESS = os.path.join(REPO, "tools", "harness")
SCRATCH = r"C:\Users\black\AppData\Local\hermes\profiles\mcnabb\cache\scratch"
NODE = r"C:\Users\black\AppData\Local\hermes\tools\node-26.12.1-win32-x64"
MODULES = "C:/Users/black/.local/facteur-tooling/node_modules"
MUTROOT = os.environ.get("QM_MUT", os.path.join(SCRATCH, "qm-mut"))
SUITE = "prices.lua"

PRICES = os.path.join("Data", "Prices.lua")
JUDGE = os.path.join("Logic", "Judge.lua")

# The whole CJ-then-Auctionator body of Prices.Quote, used by mutant i.
QUOTE_BODY_OLD = (
    "    local entry = Prices.Stats(id)\n"
    "    if entry and entry.minUnit then\n"
    "        tally[id] = \"CJ\"\n"
    "        viaTally[id] = nil\n"
    "        return { unit = math.floor(entry.minUnit + 0.5), source = \"CJ\" }\n"
    "    end\n"
    "    local unit, age, via = AuctionatorUnit(id, link)\n"
    "    if unit then\n"
    "        tally[id] = \"Auctionator\"\n"
    "        viaTally[id] = via\n"
    "        return { unit = unit, source = \"Auctionator\", ageDays = age, via = via }\n"
    "    end\n"
)
QUOTE_BODY_NEW = (
    "    local unit, age, via = AuctionatorUnit(id, link)   -- MUTANT: Auctionator first\n"
    "    if unit then\n"
    "        tally[id] = \"Auctionator\"\n"
    "        viaTally[id] = via\n"
    "        return { unit = unit, source = \"Auctionator\", ageDays = age, via = via }\n"
    "    end\n"
    "    local entry = Prices.Stats(id)\n"
    "    if entry and entry.minUnit then\n"
    "        tally[id] = \"CJ\"\n"
    "        viaTally[id] = nil\n"
    "        return { unit = math.floor(entry.minUnit + 0.5), source = \"CJ\" }\n"
    "    end\n"
)

# (name, file, original, replacement, expected FAIL text, what it breaks)
# RETIRED BY QM-086 -- dead mutants found by the triage of the pre-QM-062
# generation. Each line names the card that replaced the code the pattern
# patched (or the release commit when the change landed without its own card).
# The list is the record; nothing leaves without a reason.
#
#   iv look-loses-sources -- Judge's `look` verdict no longer assembles its own source
#       list: QM-079/QM-087 moved the reagent verdict and Prices.TriedText carries the
#       sources now (mutate-qm087.py M2 asserts exactly that check).
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("i auctionator-before-cj", PRICES,
     QUOTE_BODY_OLD, QUOTE_BODY_NEW,
     "[1] CJ wins: the row's priceSource is CJ",
     "Auctionator is consulted before CJ, so a CJ price loses to an Auctionator one"),
    ("ii unguarded-api-throw", PRICES,
     "        local ok, value = pcall(byID, AUC_CALLER, id)",
     "        local ok, value = true, byID(AUC_CALLER, id)   -- MUTANT: no pcall",
     "[3] a public API that throws is swallowed",
     "an Auctionator API that throws propagates out of the price lookup"),
    ("iii zero-is-a-price", PRICES,
     "    if not answered or not Worth(price) then return nil end",
     "    if not answered or (not Worth(price) and price ~= 0) then return nil end   -- MUTANT",
     "[4] GetPrice returning 0 is not a price",
     "a 0 price is accepted and the item goes to the AH with nothing"),
    ("v age-always-shown", PRICES,
     "        if type(ageDays) == \"number\" and ageDays > AUC_STALE_DAYS then",
     "        if type(ageDays) == \"number\" and ageDays >= 0 then   -- MUTANT: always",
     "[5] a 3-day-old price reads exactly like a fresh one",
     "every Auctionator price shows an age, however fresh"),
    ("vi provenance-lies", PRICES,
     "        return { unit = unit, source = \"Auctionator\", ageDays = age, via = via }",
     "        return { unit = unit, source = \"CJ\", ageDays = age, via = via }   -- MUTANT",
     "[2] its row carries priceSource == Auctionator",
     "an Auctionator price is labelled as CJ"),
    ("vii tally-never-reset", JUDGE,
     "    if ns.Prices and ns.Prices.ResetTally then ns.Prices.ResetTally() end",
     "    -- MUTANT: the per-pass tally is never reset",
     "[7] a second pass counts the new bags only",
     "the /fac debug per-source counts keep the items of the previous pass"),
]


def run_suite(addon_dir):
    env = dict(os.environ)
    env["PATH"] = NODE + os.pathsep + env.get("PATH", "")
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        ["node", "run.js", addon_dir.replace("/", "\\"), "harness.lua", SUITE],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=600)
    return proc.stdout + proc.stderr


def score(out_text):
    passes = sum(1 for l in out_text.splitlines() if l.startswith("PASS"))
    fails = [l for l in out_text.splitlines() if l.startswith("FAIL")]
    return passes, fails


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base_dir = os.path.join(MUTROOT, "qm041-base")
    if os.path.isdir(base_dir):
        shutil.rmtree(base_dir)
    shutil.copytree(SRC, base_dir)
    base_pass, base_fail = score(run_suite(base_dir))
    print("baseline %-12s %d PASS / %d FAIL" % (SUITE, base_pass, len(base_fail)))
    if base_fail or base_pass == 0:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        for line in base_fail[:5]:
            print("   " + line[:160])
        return 2
    if not keep:
        shutil.rmtree(base_dir, ignore_errors=True)

    caught = 0
    missed = []
    invalid = []
    for i, (name, rel, old, new, expect, why) in enumerate(MUTANTS, 1):
        work = os.path.join(MUTROOT, "qm041-%02d" % i)
        if os.path.isdir(work):
            shutil.rmtree(work)
        shutil.copytree(SRC, work)
        path = os.path.join(work, rel)
        with open(path, "r", encoding="utf-8", newline="") as fh:
            text = fh.read()
        if old not in text:
            print("%-34s INVALID  (pattern not found in %s)" % (name, rel))
            invalid.append(name)
            continue
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(text.replace(old, new, 1))

        out_text = run_suite(work)
        passes, fails = score(out_text)
        if passes == 0 and not fails:
            print("%-34s SUITE-DID-NOT-RUN  (%s)" % (name, why))
            tail = out_text.strip().splitlines()
            if tail:
                print("   " + tail[-1][:200])
            invalid.append(name)
            continue
        named = [l for l in fails if expect in l]
        if named:
            caught += 1
            print("%-34s CAUGHT  %-3d FAIL  named: %s" % (name, len(fails), named[0][:110]))
        elif fails:
            print("%-34s WRONG-FAIL (%d) -- expected %r, got: %s"
                  % (name, len(fails), expect, fails[0][:110]))
            for line in fails[:3]:
                print("     " + line[:150])
            missed.append(name)
        else:
            if "RUN error" in out_text:
                print("%-34s RUN-ERROR (%d PASS, no named FAIL) -- the suite aborted: %s"
                      % (name, passes,
                         [l for l in out_text.splitlines() if "RUN error" in l][0][:140]))
            else:
                print("%-34s SURVIVED (%d PASS) -- %s" % (name, passes, why))
            invalid.append(name)
        if not keep:
            shutil.rmtree(work, ignore_errors=True)

    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, len(missed), len(invalid), len(MUTANTS)))
    if missed:
        print("not caught: " + ", ".join(missed))
    if invalid:
        print("INVALID: " + ", ".join(invalid))
    return 0 if (not missed and not invalid) else 1


if __name__ == "__main__":
    sys.exit(main())
