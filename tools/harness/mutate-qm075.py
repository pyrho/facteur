#!/usr/bin/env python3
"""mutate-qm075.py -- prove the QM-075 "uncoverable mark" suite is not vacuous.

-- anchors: UI/Main.lua: Main.BuildHeader, Main.HeaderMarkInfo
-- anchors: Logic/Debug.lua: HeaderMarkInfo

QM-075 (the player's third "still no logo"): QM-069 fixed WHERE the mark sits,
but a plain Texture on the WINDOW's ARTWORK layer is under anything a skin
paints on a child frame one level up -- EllesmereUI installs exactly that
(`bf:SetAllPoints(parent)` + `bf:SetFrameLevel(parent:GetFrameLevel() + 1)`) and
re-sketches on every show. So the mark moved onto its own host frame, six
levels up, painting OVERLAY/7, inset to the header band, mouse off.

Five mutants, one broken tree each, one suite run -- `media`, the suite that
owns the window's mark (block [8] is the QM-075 block).

  A  the SHIPPED shape back: the texture created on the window, ARTWORK
        -> must FAIL: [8] the mark's host is a FRAME child of the window.
  B  the host left at the window's own frame level (no raise)
        -> must FAIL: [8] ...whose frame level is GREATER than the window's,
           and the synthetic EUI sheet at window+1 draws over the mark.
  C  the host left MOUSE-ENABLED (EnableMouse(true))
        -> must FAIL: [8] a click at the centre of the title band still reaches
           the WINDOW -- the hit test is the point: in game this eats the drag.
  D  the host stretched over the whole window (SetAllPoints) instead of the band
        -> must FAIL: [8] the host is inset to the header band.
  E  /fac debug back to the old line, without layer/level/mouse/shown
        -> must FAIL: [8] /fac debug prints the coverability line.

QM-229 re-aimed E: the line's last field is now `art=%s` (the 128px master the
badge draws). The retired `ink=`/`font=` pair answered for a plate + serif F
that no longer exists, so the mutant strips the coverability facts from the
CURRENT format string instead of the QM-119 one. Expected FAIL unchanged.

Run:  python tools/harness/mutate-qm075.py
CAUGHT   = the run printed a real `FAIL  ` line naming the assertion.
SURVIVED = PASS lines and no FAIL.
INVALID  = the suite never ran (no PASS/FAIL), e.g. a load error -- not a catch,
           whatever the exit code says.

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

REPO = "C:/Users/black/wow-addons/quartermaster"
HARNESS = REPO + "/tools/harness"
SRC = REPO + "/src/Facteur"
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

M = "UI/Main.lua"
D = "Logic/Debug.lua"

HOST_CREATE = '    local markHost = CreateFrame("Frame", nil, frame)'
HOST_RECT = ('    markHost:SetPoint("TOPLEFT", frame, "TOPLEFT", bandPx, -bandPx)\n'
             '    markHost:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -bandPx, -bandPx)\n'
             '    markHost:SetHeight(HEAD_H - bandPx)')
MARK_CREATE = ('    local mark = markHost:CreateTexture("FacteurHeaderMark", "OVERLAY", nil, MARK_SUBLEVEL)')
LEVEL = "    markHost:SetFrameLevel(frameLevel + MARK_HOST_LEVEL)"
MOUSE = "    markHost:EnableMouse(false)"
NEW_LINE = ('    local line = ("mark %.1fx%.1f UI at (%.1f, %.1f) -> %s device px, '
            '%s/%d, level %d (frame %d), host mouse=%s, shown=%s, art=%s"):format(')
OLD_LINE = '    local line = ("mark %.1fx%.1f UI at (%.1f, %.1f) -> %s device px"):format('

# tag, suite, [(file, exact old text, new text)], the FAIL fragment it must print
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("A-mark-back-on-the-window-artwork", "media", [
        (M, MARK_CREATE,
            '    local mark = frame:CreateTexture("FacteurHeaderMark", "ARTWORK")'),
    ], "the mark's host is a FRAME child of the window"),
    ("B-host-level-not-raised", "media", [
        (M, LEVEL, "    markHost:SetFrameLevel(frameLevel)"),
    ], "whose frame level is GREATER than the window's"),
    ("C-host-takes-the-mouse", "media", [
        (M, MOUSE, "    markHost:EnableMouse(true)"),
    ], "a click at the centre of the title band still reaches the WINDOW"),
    ("D-host-covers-the-whole-window", "media", [
        (M, HOST_RECT, "    markHost:SetAllPoints(frame)"),
    ], "the host is inset to the header band"),
    ("E-debug-line-without-layer-or-level", "media", [
        (D, NEW_LINE, OLD_LINE),
    ], "/fac debug prints the coverability line"),
]


def run_node(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua", HARNESS + "/" + suite + ".lua"],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace",
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def fresh_copy(tag):
    dst = MUT + "/qm075-" + tag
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


def main():
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    caught = survived = invalid = 0
    for tag, suite, edits, must in MUTANTS:
        root = fresh_copy(tag)
        ok = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("APPLY FAILED %-42s (pattern gone from %s)" % (tag, rel))
                ok = False
                break
        if not ok:
            invalid += 1
            continue
        out = run_node(root, suite)
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines if l.startswith("RUN error") or "LOAD FAILED" in l
                     or l.startswith("SYNTAX") or "load error" in l]
        if not passes and not fails:
            print("INVALID  %-42s suite did not run (%d output lines)" % (tag, len(lines)))
            if run_error:
                print("         " + run_error[0][:170])
            invalid += 1
            continue
        named = [l for l in fails if must in l]
        if fails:
            caught += 1
            # a catch is only the ASSERTION we aimed at: a FAIL from an unrelated
            # block would mean the mutant broke something else and the suite's
            # coverage claim for this rule is unproven.
            state = "CAUGHT  " if named else "CAUGHT? "
            print("%s %-42s %d PASS / %d FAIL  (%s)"
                  % (state, tag, len(passes), len(fails),
                     "named assertion" if named else "NOT the named assertion: " + must))
            for l in (named or fails)[:3]:
                print("         " + l[:260])
        else:
            survived += 1
            print("SURVIVED %-42s %d PASS / 0 FAIL" % (tag, len(passes)))
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0 and caught == len(MUTANTS)) else 1


if __name__ == "__main__":
    sys.exit(main())
