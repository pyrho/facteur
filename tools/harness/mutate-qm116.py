#!/usr/bin/env python3
"""mutate-qm116.py -- prove the QM-116 field checks are not vacuous.

-- anchors: UI/Orders.lua: Field, CraftsBox, BuildAdd

Three mutants, one broken tree each, one suite run -- `orders`, the suite that
owns the + ORDER popup and the crafts boxes.

  A  a field built WITHOUT a font object: `Field` stops calling
     SetFontObject, so every box is face-less again (the popup's four and the
     crafts boxes alike).
        -> must FAIL: [16] every Order EditBox has a face and a ground
  B  Enter not wired: the popup keeps the ADD button but no field submits on
     Enter -- the pasted-link-plus-Enter gesture is dead again.
        -> must FAIL: [16] Enter is wired on every popup field
  C  the crafts boxes bypass the builder: `CraftsBox` goes back to a bare
     CreateFrame("EditBox") -- the half of the defect the popup fix would
     otherwise leave behind.
        -> must FAIL: [16] every Order EditBox has a face and a ground

Run:  python tools/harness/mutate-qm116.py
CAUGHT   = the run printed the ASSERTION the mutant was aimed at.
CAUGHT?  = it printed some other FAIL -- a broken tree, not proof of this rule.
SURVIVED = PASS lines and no FAIL.
INVALID  = the suite never ran (no PASS/FAIL), e.g. a load error.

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
HARNESS = os.environ.get("QM_HARNESS", REPO + "/tools/harness")
SRC = os.environ.get("QM_SRC", REPO + "/src/Facteur")
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

U = "UI/Orders.lua"
SUITE = "orders"

# A: the face. The one SetFontObject call in the field builder.
FONT_OBJECT = '    box:SetFontObject(_G.GameFontHighlightSmall or "GameFontHighlightSmall")\n'

# B: the Enter wiring in BuildAdd (the popup's four fields).
ENTER = ('        box:SetScript("OnEnterPressed", function(self)\n'
         '            self:ClearFocus()\n'
         '            UI.AddSubmit()\n'
         '        end)\n')

# C: the crafts box through the one builder.
CRAFTS = '    local box = Field(parent, 52, 18)\n'
CRAFTS_BARE = ('    local box = CreateFrame("EditBox", nil, parent)\n'
               '    box:SetSize(52, 18)\n'
               '    box:SetAutoFocus(false)\n')

MUTANTS = [
    ("A-field-without-a-face", [
        (U, FONT_OBJECT, ""),
    ], "[16] every Order EditBox has a face and a ground"),
    ("B-enter-not-wired", [
        (U, ENTER, ""),
    ], "[16] Enter is wired on every popup field"),
    ("C-crafts-box-bypasses-the-builder", [
        (U, CRAFTS, CRAFTS_BARE),
    ], "[16] every Order EditBox has a face and a ground"),
]


def run_node(addon_dir, suite):
    env = dict(os.environ)
    env["NODE_PATH"] = NODE_PATH
    proc = subprocess.run(
        [NODE, HARNESS + "/run.js", addon_dir, HARNESS + "/harness.lua",
         HARNESS + "/" + suite + ".lua"],
        cwd=HARNESS, env=env, capture_output=True, text=True, encoding="utf-8",
        errors="replace",
    )
    return mutguard.guard_out(proc)   # QM-253: a run that stops before the suite's
                                      # end line is INVALID, never SURVIVED


def fresh_copy(tag):
    dst = MUT + "/qm116-" + tag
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
    for tag, edits, must in MUTANTS:
        root = fresh_copy(tag)
        ok = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("APPLY FAILED %-38s (pattern gone from %s)" % (tag, rel))
                ok = False
                break
        if not ok:
            invalid += 1
            continue
        out = run_node(root, SUITE)
        lines = out.splitlines()
        passes = [l for l in lines if l.startswith("PASS")]
        fails = [l for l in lines if l.startswith("FAIL")]
        run_error = [l for l in lines if l.startswith("RUN error") or "LOAD FAILED" in l
                     or l.startswith("SYNTAX") or "load error" in l]
        if not passes and not fails:
            print("INVALID  %-38s suite did not run (%d output lines)" % (tag, len(lines)))
            if run_error:
                print("         " + run_error[0][:170])
            invalid += 1
            continue
        named = [l for l in fails if must in l]
        if fails:
            caught += 1
            state = "CAUGHT  " if named else "CAUGHT? "
            print("%s %-38s %d PASS / %d FAIL  (%s)"
                  % (state, tag, len(passes), len(fails),
                     "named assertion" if named else "NOT the named assertion: " + must))
            for l in (named or fails)[:3]:
                print("         " + l[:170])
        else:
            survived += 1
            print("SURVIVED %-38s %d PASS / 0 FAIL" % (tag, len(passes)))
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0 and caught == len(MUTANTS)) else 1


if __name__ == "__main__":
    sys.exit(main())
