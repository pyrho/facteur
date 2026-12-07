#!/usr/bin/env python3
"""mutate-qm046.py -- prove the QM-046 checks are not vacuous.

-- anchors: Logic/Gold.lua: Snapshot
-- anchors: UI/GoldGraph.lua: Scale

QM-046: gold amounts come from Syndicator and QM keeps none of its own. The
promises this script breaks on purpose, one at a time:

  (i)   QM's old saved ledger is consulted as a fallback when Syndicator is absent
  (ii)  a gold write path survives (a purse is written back into the save)
  (iii) an invented per-character age comes back in the details column
  (iv)  the provenance is ignored (every sample says "live")

QM-050 removed the account-bank purse from the gold path, so the old (v)
"account-bank folded into a character" mutant no longer has a pattern to break:
its code is gone on purpose. The three QM-050 promises live in mutate-qm050.py.

Each mutant copies src/Facteur into scratch/qm-mut/qm046-<n>, changes ONE
spot with str.replace (bail when the pattern is gone), and runs goldgraph.lua --
the suite that owns the promise. A mutant counts as CAUGHT only when a real
``FAIL`` line naming the expected check appears; ``0 PASS / 0 FAIL`` is
SUITE-DID-NOT-RUN, a pattern that no longer exists is INVALID, and a suite that
ends in ``RUN error`` is RUN-ERROR -- never "caught".

    python3 tools/harness/mutate-qm046.py [--keep]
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
MODULES = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")
MUTROOT = os.environ.get("QM_MUT", os.path.join(SCRATCH, "qm-mut"))
SUITE = "goldgraph.lua"

GOLD = os.path.join("Logic", "Gold.lua")
GRAPH = os.path.join("UI", "GoldGraph.lua")

NO_FALLBACK = """    if not api then
        -- QM-046: no Syndicator, no amounts. There is deliberately NO fallback
        -- to a number QM remembers -- a guess is worse than an honest absence.
        return snap
    end
"""

FALLBACK = """    if not api then
        -- MUTANT: QM's old saved ledger is consulted as a fallback
        local old = type(ns.db) == "table" and type(ns.db.gold) == "table" and ns.db.gold or {}
        for name, rec in pairs(old) do
            local copper = tonumber(type(rec) == "table" and rec.copper)
            if copper then
                snap.per[name] = copper
                snap.total = snap.total + copper
                snap.chars = snap.chars + 1
            end
        end
        snap.ok = snap.chars > 0
        snap.source = snap.ok and "syndicator" or "off"
        return snap
    end
"""

SAMPLE_HEAD = """    local snap = Gold.Snapshot()
    if not snap.ok then
"""

SAMPLE_WRITE = """    local snap = Gold.Snapshot()
    -- MUTANT: a gold write path survives
    if type(ns.db) == "table" then
        ns.db.gold = type(ns.db.gold) == "table" and ns.db.gold or {}
        ns.db.gold[(ns.PlayerName and ns.PlayerName()) or "?"] = { copper = snap.total }
    end
    if not snap.ok then
"""

SEEN_TEXT = '            r.seen:SetText(row.live and "live" or "syndicator")\n'

AGE_TEXT = '            r.seen:SetText(row.live and "live" or "3d ago")   -- MUTANT: an invented age\n'

SOURCE_RULE = """    if records > 0 then
        snap.source = "syndicator"
    elseif live > 0 then
        snap.source = "live"
    end
"""

SOURCE_FLAT = """    if live >= 0 then snap.source = "live" end   -- MUTANT: provenance ignored
"""

# (name, file, original, replacement, expected FAIL text, what it breaks)
# RETIRED BY QM-086 -- dead mutants found by the triage of the pre-QM-062
# generation. Each line names the card that replaced the code the pattern
# patched (or the release commit when the change landed without its own card).
# The list is the record; nothing leaves without a reason.
#
#   i  ledger-fallback -- the no-Syndicator fallback block is gone: QM-067 made
#      Facteur's ledger the source (notes/thinking/QM-067.md).
#
#   iii invented-age / iv provenance-ignored -- `row.live and 'live' or 'syndicator'`
#      and the snap.source branch became Credits' provenance in QM-066/067;
#      mutate-goldledger.py owns it.
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("ii write-path-survives", GOLD, SAMPLE_HEAD, SAMPLE_WRITE,
     "[18] no file reads or writes ns.db.gold",
     "a sample writes a purse back into the save file"),
]


def run_suite(addon_dir):
    env = dict(os.environ)
    env["PATH"] = NODE + os.pathsep + env.get("PATH", "")
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        ["node", "run.js", addon_dir, "harness.lua", SUITE],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=900)
    return proc.stdout + proc.stderr


def score(out_text):
    passes = sum(1 for l in out_text.splitlines() if l.startswith("PASS"))
    fails = [l for l in out_text.splitlines() if l.startswith("FAIL")]
    return passes, fails


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base_dir = os.path.join(MUTROOT, "qm046-base")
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
        work = os.path.join(MUTROOT, "qm046-%02d" % i)
        if os.path.isdir(work):
            shutil.rmtree(work)
        shutil.copytree(SRC, work)
        path = os.path.join(work, rel)
        with open(path, "r", encoding="utf-8", newline="") as fh:
            text = fh.read()
        if old not in text:
            print("%-26s INVALID  (pattern not found in %s)" % (name, rel))
            invalid.append(name)
            continue
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(text.replace(old, new, 1))

        out_text = run_suite(work)
        passes, fails = score(out_text)
        if passes == 0 and not fails:
            print("%-26s SUITE-DID-NOT-RUN  (%s)" % (name, why))
            tail = out_text.strip().splitlines()
            if tail:
                print("   " + tail[-1][:200])
            invalid.append(name)
            continue
        named = [l for l in fails if expect in l]
        if named:
            caught += 1
            print("%-26s CAUGHT  %-3d FAIL  named: %s" % (name, len(fails), named[0][:110]))
        elif fails:
            print("%-26s WRONG-FAIL (%d) -- expected %r, got: %s"
                  % (name, len(fails), expect, fails[0][:110]))
            for line in fails[:3]:
                print("     " + line[:150])
            missed.append(name)
        else:
            if "RUN error" in out_text:
                abort = [l for l in out_text.splitlines() if "RUN error" in l][0]
                print("%-26s RUN-ERROR (%d PASS) -- the suite aborted: %s"
                      % (name, passes, abort[:140]))
            else:
                print("%-26s SURVIVED (%d PASS) -- %s" % (name, passes, why))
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
