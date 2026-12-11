#!/usr/bin/env python3
"""mutate-qm214.py -- the + ITEM popup is SIZED TO ITS CONTENT, not to a box.

QM-214 replaced the popup's fixed 340x200 backdrop with a height computed from
what is on screen (no result block = no result height). The defect it fixes is
exactly the one the player reported: a 340x200 box whose content stopped near
160, so the empty band under the last row made the popup read as broken.

  fixed  AddLayout hands the frame the OLD fixed 340x200 again, so the footer
         stops floating on the content's last line
         -> "[15] an empty search is exactly its content tall -- no dead band"
                                                                    (stockux.lua)

Run:  python3 tools/harness/mutate-qm214.py [tag ...]
CAUGHT   = a real `FAIL  <check name>` line naming the check above.
SURVIVED = PASS lines and no FAIL naming it.
INVALID  = the pattern is not in the file EXACTLY ONCE, or the suite did not run.
           An unappliable mutant is a RED, never a skip.
-- anchors: UI/Stock.lua: AddLayout, BuildAdd
-- suite:   stockux.lua
"""
import os
import shutil
import subprocess
import tempfile

REPO = os.environ.get("QM_REPO", os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
NODE = os.environ.get("QM_NODE", "node")
NODE_PATH = os.environ.get("QM_NODE_MODULES", os.path.expanduser("~/.local/facteur-tooling/node_modules"))

STOCK = "/UI/Stock.lua"

FIXED_OLD = """    pop:SetSize(POP_W, height)
    pop:SetHeight(height)"""
FIXED_NEW = """    pop:SetSize(340, 200)
    pop:SetHeight(200)"""

MUTANTS = [
    ("fixed", FIXED_OLD, FIXED_NEW,
     "[15] an empty search is exactly its content tall -- no dead band"),
]


def run(src):
    env = dict(os.environ, NODE_PATH=NODE_PATH)
    p = subprocess.run([NODE, HARNESS + "/run.js", src, HARNESS + "/harness.lua",
                        HARNESS + "/stockux.lua"],
                       cwd=HARNESS, env=env, capture_output=True, text=True, timeout=300)
    out = p.stdout + p.stderr
    return ([x for x in out.splitlines() if x.startswith("PASS")],
            [x for x in out.splitlines() if x.startswith("FAIL")], out)


def main():
    tmp = tempfile.mkdtemp(prefix="mut-qm214-")
    try:
        base = tmp + "/base"
        shutil.copytree(SRC, base)
        passes, fails, out = run(base)
        print("baseline: %d PASS / %d FAIL" % (len(passes), len(fails)))
        if not passes or fails or "RUN error" in out:
            print("BASELINE IS NOT GREEN -- refusing to score mutants")
            return 2
        caught = survived = invalid = 0
        for name, old, new, needle in MUTANTS:
            dst = tmp + "/" + name
            shutil.copytree(SRC, dst)
            path = dst + STOCK
            text = open(path, encoding="utf-8").read()
            if text.count(old) != 1:
                print("INVALID %s: needle count=%d" % (name, text.count(old)))
                invalid += 1
                continue
            open(path, "w", encoding="utf-8").write(text.replace(old, new, 1))
            ps, fs, result = run(dst)
            hit = next((line for line in fs if needle in line), None)
            if hit:
                print("CAUGHT %s: %s" % (name, hit))
                caught += 1
            else:
                print("SURVIVED %s: named failure missing (%d PASS / %d FAIL)"
                      % (name, len(ps), len(fs)))
                survived += 1
        print("caught=%d survived=%d invalid=%d of %d"
              % (caught, survived, invalid, len(MUTANTS)))
        return 0 if caught == len(MUTANTS) and invalid == 0 and survived == 0 else 1
    finally:
        shutil.rmtree(tmp)


if __name__ == "__main__":
    raise SystemExit(main())
