#!/usr/bin/env python3
"""QM-184: prove native AH staging, visible feedback, and no purchase calls.

QM-205: this script shipped with NO anchors header, so the sweep's anchor guard
skipped it on every run since it was registered -- it has never proven anything
in a release gate. The three literals it patches are all still in
UI/Auction.lua's BUY handoff, so the header is the whole fix.

-- anchors: UI/Auction.lua: StageBuyResult, rowText, plan.units
-- suite:   ahpanel.lua

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
mutguard.guard_out() (tools/harness/mutguard.py) enforces that here, and
tools/harness/test-mutguard.py proves it for every registered runner.
"""
import os, shutil, subprocess, tempfile
import mutguard   # QM-253: a mutant run must reach its suite's end line to count

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

MUTANTS = [
    ("quantity", "local okQuantity = pcall(trigger, ahf, event, plan.units)",
     "local okQuantity = pcall(trigger, ahf, event, 0)",
     "[13] (c) commodity selects its native detail page and exact quantity"),
    ("visible", 'rowText = ("Staged x%d; %s; review AH + price."):format(plan.units, Money(plan.cost))',
     'rowText = ("Staged x%d; %s; review AH + price."):format(plan.units, Money(0))',
     "[13] (c) visible row names expected cost and human purchase action"),
    ("purchase", "local staged, kindOrObstacle = StageBuyResult(itemID, plan)",
     "C_AuctionHouse.StartCommoditiesPurchase(itemID, plan.units)\n    local staged, kindOrObstacle = StageBuyResult(itemID, plan)",
     "[13] ...the one press lives in the panel, and it is the only one"),
]

def run(src):
    env = dict(os.environ, NODE_PATH=NODE_PATH)
    p = subprocess.run([NODE, HARNESS + "/run.js", src, HARNESS + "/harness.lua", HARNESS + "/ahpanel.lua"],
                       cwd=HARNESS, env=env, capture_output=True, text=True, timeout=300)
    out = mutguard.guard_out(p)
    return [x for x in out.splitlines() if x.startswith("PASS")], [x for x in out.splitlines() if x.startswith("FAIL")], out

def main():
    tmp = tempfile.mkdtemp(prefix="qm184-mut-")
    try:
        base = tmp + "/base"
        shutil.copytree(SRC, base)
        passes, fails, out = run(base)
        print("baseline: %d PASS / %d FAIL" % (len(passes), len(fails)))
        if not passes or fails or "RUN error" in out:
            print("BASELINE RED; refusing to score mutants")
            return 2
        caught = invalid = 0
        for name, old, new, needle in MUTANTS:
            dst = tmp + "/" + name
            shutil.copytree(SRC, dst)
            path = dst + "/UI/Auction.lua"
            text = open(path, encoding="utf-8").read()
            if text.count(old) != 1:
                print("INVALID %s: needle count=%d" % (name, text.count(old)))
                invalid += 1
                continue
            open(path, "w", encoding="utf-8").write(text.replace(old, new, 1))
            ps, fs, result = run(dst)
            if any(needle in line for line in fs):
                print("CAUGHT %s: %s" % (name, next(line for line in fs if needle in line)))
                caught += 1
            elif not ps and not fs:
                # QM-253: a suite that stopped before its end line leaves no
                # scoreable line at all -- that is INVALID, never SURVIVED.
                print("INVALID %s: the suite did not run (0 PASS / 0 FAIL) %s"
                      % (name, (result.strip().splitlines() or [""])[-1][:140]))
                invalid += 1
            else:
                print("SURVIVED %s: named failure missing (%d PASS / %d FAIL)" % (name, len(ps), len(fs)))
                invalid += 1
        print("caught=%d survived=%d invalid=%d of %d" % (caught, 3-caught-invalid, invalid, 3))
        return 0 if caught == 3 and invalid == 0 else 1
    finally:
        shutil.rmtree(tmp)

if __name__ == "__main__":
    raise SystemExit(main())
