#!/usr/bin/env python3
"""mutate-qm069.py -- prove the QM-069 containment suite is not vacuous.

-- anchors: UI/Main.lua: Main.BuildHeader, MARK_SUBLEVEL

QM-069 (the header mark drawn BELOW the title band: a TOPLEFT anchor fed a CENTRE
offset). Four mutants the card names, plus one for the decision it left open
(centre on the BAND, not the frame's midline). One broken tree each, one suite
run -- `media`, the suite that owns the window's mark.

  A  the shipped bug back: TOPLEFT anchor + "-(HEAD_H/2 + markPx/2)"
        -> must FAIL: [7] the whole badge rect is INSIDE the header band.
  B  a mark 2 UI px wider than the offset leaves room for (title anchor and
     centre offset unchanged, size +2)
        -> must FAIL: [7] mark right edge + 6 <= title left edge.
     The 6 px gap is what the code reserves, so +2 already eats 2 of it; the
     quads begin to touch at +8, and the assertion is the GAP, so +2 is the
     smallest change the suite has to see.
  C  the mark behind the band it is centred in (BACKGROUND instead of OVERLAY)
        -> must FAIL: [8] ...and the mark paints OVERLAY at sublevel 7 on it.
  D  a 16-UI-UNIT size (QM-064's regression: 10 device px at uiScale 0.64)
        -> must FAIL: [7] the badge is drawn at >= 16 PHYSICAL px.
  E  centred on the FRAME's midline (-HEAD_H/2) instead of the band's
        -> must FAIL: [7] ...centred in that band, not merely overlapping it.
     This is the choice QM-069 made with numbers (0.5 device px, equal margins);
     E is inside the band, so ONLY that assertion can catch it -- without E the
     centring rule is a comment, not a test.

Run:  python tools/harness/mutate-qm069.py
CAUGHT   = the run printed a real `FAIL  ` line.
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

ANCHOR = '    mark:SetPoint("CENTER", frame, "TOPLEFT", 16 + markPx / 2, markY)'

# tag, suite, [(file, exact old text, new text)], the FAIL fragment it must print
# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("A-topLeft-anchor-with-the-centre-offset", "media", [
        (M, ANCHOR,
            '    mark:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -(HEAD_H / 2) - markPx / 2)'),
    ], "INSIDE the header band"),
    ("B-mark-2px-wider-than-the-gap-leaves", "media", [
        (M, "    mark:SetSize(markPx, markPx)",
            "    mark:SetSize(markPx + 2, markPx + 2)"),
    ], "mark right edge + 6 <= title left edge"),
    ("C-mark-behind-the-band", "media", [
        (M, '    local mark = markHost:CreateTexture("FacteurHeaderMark", "OVERLAY", nil, MARK_SUBLEVEL)',
            '    local mark = markHost:CreateTexture("FacteurHeaderMark", "BACKGROUND", nil, MARK_SUBLEVEL)'),
    ], "the mark paints OVERLAY at sublevel 7"),
    ("D-a-16-ui-unit-mark", "media", [
        (M, "    local markPx = math.ceil(Main.PhysPx(MARK_PHYS) - 1e-9)",
            "    local markPx = 16"),
    ], ">= 16 PHYSICAL px"),
    ("E-centred-on-the-frame-not-the-band", "media", [
        (M, "    local markY = -(HEAD_H / 2) - bandPx / 2",
            "    local markY = -(HEAD_H / 2)"),
    ], "centred in that band"),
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
    dst = MUT + "/qm069-" + tag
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
                print("         " + l[:170])
        else:
            survived += 1
            print("SURVIVED %-42s %d PASS / 0 FAIL" % (tag, len(passes)))
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0 and caught == len(MUTANTS)) else 1


if __name__ == "__main__":
    sys.exit(main())
