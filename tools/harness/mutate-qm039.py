#!/usr/bin/env python3
"""mutate-qm039.py -- prove the QM-039 checks are not vacuous.

-- anchors: Logic/Gold.lua: Snapshot
-- anchors: UI/GoldGraph.lua: Scale

QM-039 (gold chart): each bar is a stack of one segment per character, measured
from the per-toon ledger, with a details section under the plot. The promises
this script breaks on purpose, one at a time:

  (i)   `per` ignored -> every bar a single band
  (ii)  the segments do not sum to the bar height
  (iii) a toon last seen outside the window draws at FULL alpha (not half)
  (iv)  a sample's `total` is no longer the sum of its `per`
  (v)   revealing the page does not refresh the ledger

Each mutant copies src/Facteur into scratch/qm-mut/qm039-<n>, changes ONE
thing, and runs goldgraph.lua (the suite that owns the promise). A mutant counts
as CAUGHT only when a real ``FAIL`` line naming the expected check appears;
``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN, a pattern that no longer exists is
INVALID, and a suite that ends in ``RUN error`` is RUN-ERROR -- never "caught".

    python3 tools/harness/mutate-qm039.py [--keep]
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

STACK_LEGACY = """    if #names == 0 then
        local total = type(bar) == "table" and tonumber(bar.total) or 0
        return { { name = nil, legacy = true, copper = total or 0, y = 0, h = barH } }
    end
"""

STALE = "    if span and seenAt and now and (now - seenAt) > span then alpha = alpha / 2 end\n"

# QM-046: the sample line carries the source now.
ROW = "    local row = { t = now, total = total, chars = chars, per = per, source = snap.source }\n"

# QM-046: the draw reads the source itself (no ledger write before it).
DRAW_SOURCE = """        local ok, got = pcall(ns.Gold.Snapshot)
        if ok and type(got) == "table" then snap = got end
    end
"""

# (name, file, original, replacement, expected FAIL text, what it breaks)
# RETIRED BY QM-086 -- dead mutants found by the triage of the pre-QM-062
# generation. Each line names the card that replaced the code the pattern
# patched (or the release commit when the change landed without its own card).
# The list is the record; nothing leaves without a reason.
#
#   iv total-not-the-sum -- the snapshot row literal (t, total, chars, per, source)
#       was replaced when QM-067 made Facteur's ledger the only source for purses
#       (notes/thinking/QM-067.md). Logic/Gold.lua builds no such row any more;
#       mutate-goldledger.py owns the reads that replaced it.
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("i per-ignored-single-band", GRAPH,
     STACK_LEGACY,
     "    if true then   -- MUTANT: no breakdown, every bar one band\n"
     "        local total = type(bar) == \"table\" and tonumber(bar.total) or 0\n"
     "        return { { name = nil, legacy = true, copper = total or 0, y = 0, h = barH } }\n"
     "    end\n",
     "[7] one segment per character",
     "the stacked bars collapse back to one band per bar"),
    ("ii segments-do-not-sum", GRAPH,
     "        local top = barH * (cum / total)\n",
     "        local top = barH * 0.9 * (cum / total)   -- MUTANT: 10% of the bar goes missing\n",
     "[7] the segment heights sum to the bar height within 1e-6",
     "the stacked bands leave a gap at the top of every bar"),
    # QM-046 re-pin: there is no per-money age any more, so the defect this
    # breaks is the inverse -- inventing a cold toon when no age is known.
    ("iii stale-at-full-alpha", GRAPH,
     STALE,
     "    if not seenAt then alpha = alpha / 2 end   -- MUTANT: no age counts as cold\n",
     "[8] the biggest purse sits on the BASELINE in the full accent (step 1)",
     "a toon with no known age is drawn as if it were stale"),
    ("v draw-ignores-source", GRAPH,
     DRAW_SOURCE,
     "    end   -- MUTANT: the draw never reads the source\n",
     "[4] one sample = the empty state",
     "the page draws whatever it last had instead of reading Syndicator"),
]


def run_suite(addon_dir):
    env = dict(os.environ)
    env["PATH"] = NODE + os.pathsep + env.get("PATH", "")
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        ["node", "run.js", (addon_dir if os.name == "posix" else addon_dir.replace("/", "\\")), "harness.lua", SUITE],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=600)
    return proc.stdout + proc.stderr


def score(out_text):
    passes = sum(1 for l in out_text.splitlines() if l.startswith("PASS"))
    fails = [l for l in out_text.splitlines() if l.startswith("FAIL")]
    return passes, fails


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base_dir = os.path.join(MUTROOT, "qm039-base")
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
        work = os.path.join(MUTROOT, "qm039-%02d" % i)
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
            print("%-34s CAUGHT  %-3d FAIL  named: %s" % (name, len(fails), named[0][:120]))
        elif fails:
            print("%-34s WRONG-FAIL (%d) -- expected %r, got: %s"
                  % (name, len(fails), expect, fails[0][:110]))
            for line in fails[:3]:
                print("     " + line[:150])
            missed.append(name)
        else:
            if "RUN error" in out_text:
                print("%-34s RUN-ERROR (%d PASS, no named FAIL) -- the suite aborted: %s"
                      % (name, passes, [l for l in out_text.splitlines() if "RUN error" in l][0][:140]))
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
