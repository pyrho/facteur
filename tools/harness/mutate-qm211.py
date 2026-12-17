#!/usr/bin/env python3
"""mutate-qm211.py -- prove the floating collapse mark is a MARK, not a rumour.

QM-211: the header "_" collapses Facteur to a floating button that sits where
the window was (UI/Main.lua: Main.BuildCollapseButton / Main.Minimize /
Main.ShowCollapse / Main.HideCollapse, and the window's own OnShow).

ux2 block [10] drives the production paths: Build -> Toggle (login) -> "_" ->
the mark's own OnClick -> right-click -> the combat queue -> another open, and
it reads geometry off the widgets the addon actually anchored.

  M1  OnShow SHOWS the mark instead of hiding it (the defect the player would
      report as "a Facteur square sits on top of my window")
      -> kills "[10] ...and is HIDDEN while the window is up" and
         "[10] ...and is hidden whenever the window is"
  M2  the mark's anchor drops the badge's x and keeps the header's literal 16
      (a constant re-derived instead of read off the badge's rect: the
      QM-064/QM-069 shape)
      -> kills "[10] its centre is within 4 PHYSICAL px of where the header
         badge is"

Run:  python3 tools/harness/mutate-qm211.py [tag ...]
CAUGHT   = the run printed real `FAIL  ` lines naming EVERY expected check.
SURVIVED = PASS lines and no FAIL naming one of them.
INVALID  = the suite never ran, or it stopped before its own end-of-suite
           summary (a truncated run -- mutguard.py), or the pattern is not in
           the file EXACTLY ONCE. An unappliable mutant is a RED (the sweep
           fails on invalid > 0), never a skip.
Env: QM_SRC (the addon dir to copy), QM_MUT (scratch root), QM_REPO, QM_HARNESS.
-- anchors: UI/Main.lua: Main.BuildCollapseButton, Main.HideCollapse, Main.ShowCollapse, Main:Build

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
                   or os.path.join(REPO, "scratch", "qm-mut-qm211"), "qm211")
NODE = (os.environ.get("QM_NODE") or shutil.which("node")
        or ("C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe"
            if IS_WIN else "node"))
NODE_PATH = (os.environ.get("NODE_PATH")
             or ("C:/Users/black/.local/facteur-tooling/node_modules" if IS_WIN
                 else "/home/pyrho/.local/facteur-tooling/node_modules"))

MAIN = "UI/Main.lua"

# The OnShow tail (the comment line makes the anchor unique -- Main.HideCollapse
# is also the definition site below it and the caller is the only indented one).
ONSHOW = ('        -- takes it away here, not one at a time.\n'
          '        Main.HideCollapse()')
# QM-226 (2026-12-11) moved the anchor arithmetic into Main.CollapseAnchor, so
# the QM-211 text (b:SetPoint("CENTER", frame, "TOPLEFT", bx, by)) now exists
# TWICE -- the build and the show. Re-aimed at the ONE derivation it was really
# about: drop the badge's x for the window's own edge.
ANCHOR = "    local bx = (tonumber(pose and pose.left) or 16) + markPx / 2"

HIDDEN = "[10] ...and is HIDDEN while the window is up"
GHOST = "[10] ...and is hidden whenever the window is"
CENTRE = "[10] its centre is within 4 PHYSICAL px of where the header badge is"

# (tag, what, file, old, new, needles that must appear in FAIL lines)
MUTANTS = [
    ("M1", "OnShow SHOWS the mark: a Facteur square on top of the open window",
     MAIN, ONSHOW,
     '        -- takes it away here, not one at a time.\n'
     '        Main.ShowCollapse()',
     (HIDDEN, GHOST)),
    ("M2", "the mark's anchor is the window edge again, not the badge's own x",
     MAIN, ANCHOR,
     '    local bx = markPx / 2   -- MUTANT: a literal, not the badge rect',
     (CENTRE,)),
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
    for tag, what, rel, old, new, needles in MUTANTS:
        if only and tag not in only:
            continue
        total += 1
        root = fresh_copy(tag)
        if not apply(root, rel, old, new):
            print("INVALID  %-3s APPLY FAILED: %r is not in %s exactly once"
                  % (tag, old[:60], rel))
            invalid += 1
            continue
        out = run_node(root, "ux2.lua")
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines
                     if l.startswith("RUN error") or "LOAD error" in l or l.startswith("SYNTAX")]
        named = {needle: [l for l in fails if needle in l] for needle in needles}
        missing = [needle for needle in needles if not named[needle]]
        if not passes and not fails:
            print("INVALID  %-3s %s -- the suite did not run (SUITE-DID-NOT-RUN)" % (tag, what))
            for l in run_error[:1]:
                print("         " + l[:170])
            invalid += 1
        elif not missing:
            print("CAUGHT   %-3s %s\n         %d PASS / %d FAIL -- %s"
                  % (tag, what, len(passes), len(fails),
                     " | ".join(named[n][0][:110] for n in needles)))
            caught += 1
        else:
            print("SURVIVED %-3s %s\n         %d PASS / %d FAIL (no FAIL naming %s)"
                  % (tag, what, len(passes), len(fails), repr(missing)))
            for l in fails[:2]:
                print("         " + l[:170])
            survived += 1
    print("\ncaught=%d survived=%d invalid=%d of %d" % (caught, survived, invalid, total))
    return 0 if (survived == 0 and invalid == 0) else 1


if __name__ == "__main__":
    sys.exit(main())
