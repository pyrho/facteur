#!/usr/bin/env python3
"""mutate-qm192.py -- prove the BUY staging resolves IsShown from the FRAME.

-- anchors: UI/Auction.lua: StageBuyResult, AHOpen

QM-192: `StageBuyResult` refused every live press with "the Blizzard auction
house state is unavailable" because it read `rawget(ahf, "IsShown")`. On 16001
the widget methods live on the frame's metatable, so rawget finds nothing while
normal indexing (the shape `AHOpen` above has used in game for releases) does.

The harness could not see it: `fakeAH` and the QM-184 stub stored IsShown as an
OWN field, so a rawget succeeded in the fake and the player got the refusal.
Both stubs now inherit IsShown from a metatable (ahpanel.lua FRAME_METHODS), and
these mutants break the resolution in a copy of src:

  M1  rawget(ahf, "IsShown") -- the shipped defect, reintroduced verbatim
  M2  ahf.isShown           -- any other spelling that only normal indexing
                               would have caught (a lowercase "cleanup")

Each must print a real `FAIL  <check name>` line naming the staging check.
The baseline runs FIRST: a red baseline refuses to score.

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
MUT_ROOT = os.environ.get("QM_MUT") or tempfile.mkdtemp(prefix="qm192-mut-")

FIXED = "    local shownFn = ahf.IsShown"

MUTANTS = [
    ("rawget", FIXED, '    local shownFn = rawget(ahf, "IsShown")',
     "[13] (c) the press stages the commodity handoff and returns true"),
    ("spelling", FIXED, "    local shownFn = ahf.isShown",
     "[13] (c3) the BUY staging resolves that inherited IsShown and stages"),
]

def run(src):
    env = dict(os.environ, NODE_PATH=NODE_PATH)
    p = subprocess.run([NODE, HARNESS + "/run.js", src, HARNESS + "/harness.lua", HARNESS + "/ahpanel.lua"],
                       cwd=HARNESS, env=env, capture_output=True, text=True, timeout=300)
    out = mutguard.guard_out(p)
    return [x for x in out.splitlines() if x.startswith("PASS")], [x for x in out.splitlines() if x.startswith("FAIL")], out

def main():
    tmp = MUT_ROOT
    os.makedirs(tmp, exist_ok=True)
    try:
        base = tmp + "/base"
        shutil.copytree(SRC, base)
        passes, fails, out = run(base)
        print("baseline: %d PASS / %d FAIL" % (len(passes), len(fails)))
        if not passes or fails or "RUN error" in out:
            print("BASELINE RED; refusing to score mutants")
            return 2
        caught = survived = invalid = 0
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
            elif "RUN error" in result and not fs:
                print("INVALID %s: the suite did not run (RUN error, no FAIL line)" % name)
                invalid += 1
            else:
                print("SURVIVED %s: named failure missing (%d PASS / %d FAIL)" % (name, len(ps), len(fs)))
                survived += 1
        total = len(MUTANTS)
        print("caught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
        return 0 if caught == total and survived == 0 and invalid == 0 else 1
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

if __name__ == "__main__":
    raise SystemExit(main())
