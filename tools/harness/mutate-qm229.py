#!/usr/bin/env python3
"""mutate-qm229.py -- prove the three QM-229 pins catch their own defects.

QM-229 (player screenshot, 0.29.39): two Orders header labels sat over the wrong
column, three rows of dim grey did not separate, and the badge was a serif F on
an accent plate drawn from a 32px icon. The suites that own the behaviour are
`orders.lua` block [24] (alignment + ground maths) and `qm119.lua` (the art).

  MA  one header label keeps a literal offset of its own (the 0.29.39 shape,
      ITEM + 15 px, so the log names the word the card names)
      -> kills "[22]/[24] ... every label's left edge is its own cell's"
  MB  the dim step goes back to 0.53
      -> kills "clears 7.0:1" (the ratio that step produces is 5.85:1, under the
         pin's floor -- a 4.5 floor would have stayed green; round-2 review)
         and "[24] ... the dim step it rides is >= 0.70 alpha"
  MC  the row stripe stops alternating (every row the same ground)
      -> kills "[24] consecutive rows never share the same ground"
  MD  the badge goes back to a plain solid plate instead of the mark art
      -> kills "[1] the badge asks for the 128px master" (qm119)
  ME  the badge paints the LIVE ACCENT again (the retired plate)
      -> kills "[2] a light accent does NOT recolour the badge" (qm119)
  MF  the badge is drawn at twice the 128px source (an upscale)
      -> kills "[1] drawn at 16 PHYSICAL px at uiScale 0.64" (qm119)
  MG  the ACTIONS box shrinks back to one button wide under a 42 px word
      -> kills "[19] ... and its word fits the box it draws in" (orders)

Run:  python3 tools/harness/mutate-qm229.py [tag ...]
CAUGHT   = the run printed real `FAIL  ` lines naming EVERY expected check.
SURVIVED = PASS lines and no FAIL naming one of them.
INVALID  = the suite never ran, or it stopped before its own end-of-suite
           summary (a truncated run -- mutguard.py), or the pattern is not in
           the file EXACTLY ONCE. An unappliable mutant is a RED (the sweep
           fails on invalid > 0), never a skip.
Env: QM_SRC (the addon dir to copy), QM_MUT (scratch root), QM_REPO, QM_HARNESS.
-- anchors: UI/Orders.lua: LayoutHeader, MakeRow
-- anchors: UI/Skin.lua: FALLBACK.textAlpha
-- anchors: UI/Main.lua: BuildHeader, markPx, PaintMark, mark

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
HARNESS = os.environ.get("QM_HARNESS") or os.path.join(REPO, "tools", "harness")
SRC = os.environ.get("QM_SRC") or os.path.join(REPO, "src", "Facteur")
MUT = os.path.join(os.environ.get("QM_MUT")
                   or os.path.join(REPO, "scratch", "qm-mut-qm229"), "qm229")
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or ("C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
            if IS_WIN else "node"))
NODE_PATH = (os.environ.get("NODE_PATH")
             or ("C:/Users/black/.local/facteur-tooling/node_modules" if IS_WIN
                 else "/home/pyrho/.local/facteur-tooling/node_modules"))

ORDERS = "UI/Orders.lua"
SKIN = "UI/Skin.lua"
MAIN = "UI/Main.lua"

# the tier-2 placement, as it ships: one TOPLEFT anchor from the column box
TIER2 = '        h.fs:SetPoint("TOPLEFT", page, "TOPLEFT", PAD + h.col, -top1)'
# QM-233: the one header line has no `h.right` branch left (one anchor table,
# LEFT for every column), so the drift mutant moves ONE column's label off its
# cell -- ITEM (the one the card names), the same 15 px the old literal was.
# Lua 5.1 has no unary plus: `+ ((...))` is a SYNTAX error and the suite dies
# with 9 PASS / 0 FAIL, which scores as SURVIVED. Write `h.col + (...)`.
TIER2_FIXED = ('        h.fs:SetPoint("TOPLEFT", page, "TOPLEFT", '
               'PAD + h.col + ((h.key == "item" and 15) or 0), -top1)')

# the ACTIONS box's width: the X's, or the word's ink. Mutating the MEASURE
# (not one call site) is what both the layout and the draw read, so the box
# really is one button wide when the mutant lands.
ACTIONS_W = '    local ink = S.actionsHead and tonumber(S.actionsHead:GetStringWidth()) or 0'
ACTIONS_BOX = '    local ink = 0'

# the dim step of the text ramp
DIM = "    textAlpha   = { primary = 1.0, dim = 0.72, section = 0.41 },"
DIM_OLD = "    textAlpha   = { primary = 1.0, dim = 0.53, section = 0.41 },"

# the row stripe's alternation by pool slot
STRIPE = ('    local stripe = ((i % 2) == 0) and (C.stripeEven or { 0, 0, 0, 0.20 })\n'
          '        or (C.stripeOdd or { 0, 0, 0, 0.10 })')
STRIPE_FLAT = '    local stripe = (C.stripeOdd or { 0, 0, 0, 0.10 })'

# the badge: the mark art, painted white, at the badge's own size
BADGE_ART = '    mark:SetTexture(markPath)'
BADGE_PLATE = '    mark:SetTexture("Interface\\\\Buttons\\\\WHITE8X8")'
PAINT_WHITE = '        ns.PaintTex(mark, { 1, 1, 1, 1 })'
PAINT_ACCENT = '        ns.PaintTex(mark, { 0.31, 0.545, 0.741, 1 })'
MARK_PX = '    local markPx = math.ceil(Main.PhysPx(MARK_PHYS) - 1e-9)'
MARK_PX_BIG = '    local markPx = 200'

ALIGN = "every label's left edge is its own cell's"
# MB must redden BOTH the discriminating ratio pin and the alpha floor. The
# ratio is the one the card named; before round 3 its floor (4.5) sat under the
# 5.85:1 that 0.53 scores, so only the alpha check ever fired.
CONTRAST = ("clears 7.0:1", "the dim step it rides is >= 0.70 alpha")
STRIPED = "consecutive rows never share the same ground"
ART = "[1] the badge asks for the 128px master"
NORECOLOUR = "[2] a light accent does NOT recolour the badge"
PHYSPX = "[1] drawn at 16 PHYSICAL px at uiScale 0.64"
ACTFIT = "its word fits the box it draws in"

# (tag, what, file, old, new, needles, suite)
MUTANTS = [
    ("MA", "the COST header keeps a literal offset of its own (the defect shape)",
     ORDERS, TIER2, TIER2_FIXED, (ALIGN,), "orders.lua"),
    ("MB", "the dim step goes back to 0.53 (dim grey on near-black)",
     SKIN, DIM, DIM_OLD, CONTRAST, "orders.lua"),
    ("MC", "the row stripe stops alternating (every row the same ground)",
     ORDERS, STRIPE, STRIPE_FLAT, (STRIPED,), "orders.lua"),
    ("MD", "the badge goes back to a plain solid plate",
     MAIN, BADGE_ART, BADGE_PLATE, (ART,), "qm119.lua"),
    ("ME", "the badge paints the LIVE ACCENT again (the retired plate)",
     MAIN, PAINT_WHITE, PAINT_ACCENT, (NORECOLOUR,), "qm119.lua"),
    ("MF", "the badge is drawn at twice its 128px source (an upscale)",
     MAIN, MARK_PX, MARK_PX_BIG, (PHYSPX,), "qm119.lua"),
    ("MG", "the ACTIONS box shrinks back to one button wide under a 42 px word",
     ORDERS, ACTIONS_W, ACTIONS_BOX, (ACTFIT,), "orders.lua"),
]


def fresh_copy(tag):
    dst = os.path.join(MUT, tag)
    if os.path.isdir(dst):
        shutil.rmtree(dst)
    os.makedirs(dst)
    shutil.copytree(SRC, os.path.join(dst, "src"))
    return os.path.join(dst, "src")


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
    for tag, what, rel, old, new, needles, suite in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, rel, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], rel))
            invalid += 1
            continue
        out = run_node(root, suite)
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines
                     if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
        named = [l for l in fails if any(n in l for n in needles)]
        missing = [n for n in needles if not any(n in l for l in fails)]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in run_error[:1]:
                print("         " + l[:170])
            invalid += 1
        elif named and not missing:
            print("CAUGHT   %-3s %s\n         %d PASS / %d FAIL -- %s"
                  % (tag, what, len(passes), len(fails), named[0][:140]))
            caught += 1
        else:
            print("SURVIVED %-3s %s\n         %d PASS / %d FAIL (no FAIL naming %r)"
                  % (tag, what, len(passes), len(fails), missing or needles))
            if fails:
                print("         " + fails[0][:170])
            survived += 1
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
