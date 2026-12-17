#!/usr/bin/env python3

"""mutate-qm149.py -- prove the Orders table's header and cells read ONE anchor table.

Player report (2026-12-07, uiScale 0.64, 0.29.23): the ORDERS header's two tiers
named columns that were not the ones under them -- PRICE sat right of STATE's
data, COST floated under SEND -- because 0.29.23's tier map put HAVE/BUY/PRICE/
COST at 0/194/348/504 while the columns they label sat at 0/176/304/472. The fix
is ONE table (`COLUMNS`) that both the header band and every row cell read, with
each column a GROUP of one line-1 cell and one line-2 cell, so tier 2 sits
directly under tier 1 at the same x.

  MA  the header band keeps its own literal offset for one column (the defect shape)
      -> "[22] @<scale> every label's left edge is its value's (<= 1 physical px)"
  MB  a row cell keeps a per-row literal x instead of the table's (the drift that
      let the two lists disagree)
      -> "[22] @<scale> header and cells both resolve to the table's own x"
  MC  the right column reserves the widest button group whatever the rows draw,
      so COST hangs under a SEND that is not there on a fully held page
      -> "[22] @0.64 a fully held page draws SEND + X, so the right column is 80 wide"

A mutant counts as CAUGHT only when a real FAIL line naming the expected check
appears. ``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN, a pattern that no longer
exists exactly once is INVALID (a RED, never a skip), and a suite that fails
elsewhere is not "caught".

Run:  python3 tools/harness/mutate-qm149.py [MA MB MC]
-- anchors: UI/Orders.lua: COLUMNS, LayoutHeader, MakeRow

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

IS_WIN = (os.name == "nt")
HERE = os.path.dirname(os.path.abspath(__file__))
REPO_DEFAULT = ("C:/Users/black/wow-addons/quartermaster" if IS_WIN
                else os.path.dirname(os.path.dirname(HERE)))
REPO = os.environ.get("QM_REPO") or REPO_DEFAULT
SRC = os.environ.get("QM_SRC") or os.path.join(REPO, "src", "Facteur")
HARNESS = os.environ.get("QM_HARNESS") or os.path.join(REPO, "tools", "harness")
MUT = os.path.join(os.environ.get("QM_MUT") or os.path.join(REPO, "scratch", "qm-mut-qm149"), "qm149")
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or ("C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
            if IS_WIN else "node"))
MODULES = (os.environ.get("NODE_PATH")
           or ("C:/Users/black/.local/facteur-tooling/node_modules" if IS_WIN
               else "/home/pyrho/.local/facteur-tooling/node_modules"))

ORDERS = "UI/Orders.lua"
SUITE = "orders.lua"


def native(p):
    """mutations.sh exports QM_* as MSYS paths (/c/Users/...); a native python would write to C:\\c\\Users\\..."""
    if IS_WIN and len(p) > 2 and p[0] == "/" and p[1].isalpha() and p[2] == "/":
        return p[1].upper() + ":" + p[2:]
    return p


SRC, HARNESS = native(SRC), native(HARNESS)

# MA: the tier-2 band, one column nudged by a literal of its own. QM-229 round 2
# re-aimed this at the ONE placement line both tiers now read (the per-anchor
# branch it used to patch is gone); `h.right` marks the COST column, so the
# defect is named on the word the card names.
TIER2 = '        h.fs:SetPoint("TOPLEFT", page, "TOPLEFT", PAD + h.col, -top1)'
TIER2_BAD = TIER2.replace("PAD + h.col, -top1",
                          'PAD + h.col + ((h.key == "total" and -40) or 0), -top1')

# MB: one row cell back on a per-row literal (the second list). QM-229 round 2
# re-aimed this at PlaceCell -- the line that actually PLACES a cell on every
# Draw. The creation-time copy in MakeRow was dead code (PlaceCell clears it),
# which is why this mutant used to survive.
CELL2 = ('    fs:ClearAllPoints()\n'
         '    fs:SetPoint("LEFT", row, "LEFT", c.x + off, 0)')
CELL2_BAD = ('    fs:ClearAllPoints()\n'
            '    fs:SetPoint("LEFT", row, "LEFT", (c.cell == "price") and 348 or (c.x + off), 0)')

# MC: a held page's SEND + X column reserves the widest (BUY) group anyway.
DERIVE = '    return vb + ACT_GAP + X_W'
DERIVE_BAD = '    return X_W'

MUTANTS = [
    ("MA", "the header band keeps a literal offset for ONE column (the defect shape)", TIER2, TIER2_BAD,
     "every label's left edge is its own cell's"),
    ("MB", "a row cell keeps a per-row literal x instead of the table's", CELL2, CELL2_BAD,
     "header and cells both resolve to the table's own x"),
    ("MC", "the right column reserves the widest group whatever the rows draw", DERIVE, DERIVE_BAD,
     "the ACTIONS group fills its column"),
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
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/" + suite],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace", timeout=2400,
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def main():
    only = set(sys.argv[1:])
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = total = 0
    for tag, what, old, new, needle in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, ORDERS, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once" % (tag, old[:70], ORDERS))
            invalid += 1
            continue
        out = run_node(root, SUITE)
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
                  % (tag, what, len(passes), len(fails), named[0][:150]))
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
