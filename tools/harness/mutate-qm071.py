#!/usr/bin/env python3
"""mutate-qm071.py -- prove the QM-071 band-parity suite is not vacuous.

-- anchors: UI/Main.lua: Make, PaintActionBorder

QM-071 (the player: "Just make the FILL button like the refresh button but with
the border color accented"). The CTA is the ghost with an accent border; the
filled accent rectangle is gone. Five mutants, the ones the card names. One
broken tree each, one suite run -- `ctafit`, the suite that owns the footer.

  A  the filled accent rectangle back: the CTA's BACKGROUND texture painted the
     accent at ACT.fill (the exact thing the player asked to remove)
        -> must FAIL: [band *] there is no Solid behind the CTA in the accent
           (the removed fill) -- and ...no accent FILL above .2.
  B  the accent border on the GHOST too (both buttons primary)
        -> must FAIL: [band *] the REFRESH border is C.borderControl.
  C  letterspacing back on the CTA (.06 em of its own size) -- QM-070's carve-out
     restored, which this card retired
        -> must FAIL: [band *] ...the SAME letterspacing.
  D  the CTA height back to 32 (the taller box that started the whole thread)
        -> must FAIL: [band *] the CTA is 132x26 and the ghost 92x26.
  E  the border painted ONCE at build and never repainted, so hover leaves it
     stuck at .75
        -> must FAIL: [band *] hover takes the BORDER to ACT.hover (.90).

Run:  python tools/harness/mutate-qm071.py
CAUGHT   = the run printed the ASSERTION the mutant was aimed at (`FAIL  ` ...).
CAUGHT?  = it printed some other FAIL -- a broken tree, not proof of this rule.
SURVIVED = PASS lines and no FAIL.
INVALID  = the suite never ran (no PASS/FAIL), e.g. a load error -- OR it stopped
           before its own end line (`N passed, M failure(s)`), which is a
           truncated run, not a verdict (QM-252).

QM-253: a mutant run counts only when its SUITE reached its own end line. A run
that printed PASS lines and then died -- a Lua error inside a check, a V8
out-of-memory, a reclaimed job -- never printed the suite's summary, so nothing
it printed is scoreable: it is INVALID, never SURVIVED and never CAUGHT.
This runner enforces the rule itself: the QM-252 `END` regex below refuses a
truncated run. It imports no mutguard; tools/harness/test-mutguard.py still
drives this file's real code and proves the behaviour.
"""
import os
import re
import shutil
import subprocess
import sys

REPO = "C:/Users/black/wow-addons/quartermaster"
HARNESS = REPO + "/tools/harness"
SRC = REPO + "/src/Facteur"
MUT = os.environ.get("QM_MUT", REPO + "/scratch/qm-mut")
NODE = os.environ.get("QM_NODE", "C:/Users/black/AppData/Local/hermes/tools/node-26.12.1-win32-x64/node.exe")
NODE_PATH = os.environ.get("QM_NODE_MODULES", "C:/Users/black/.local/facteur-tooling/node_modules")

M = "UI/Main.lua"
SUITE = "ctafit"

# ---- QM-252: a run is evidence only when the SUITE reached its own end line.
# ctafit's last act is `N passed, M failure(s)` (ctafit.lua). A run killed
# mid-file -- a Lua error, a V8 out-of-memory -- leaves PASS lines, no FAIL and
# NO end line, and used to score SURVIVED: that is how 16 mutants read as
# survivors while the same bytes caught every one of them from a complete run.
END = re.compile(r"^\d+ passed, \d+ failure\(s\)$", re.M)

# QM-105: mutations.sh runs this sweep against a FROZEN export of the tree
# and hands the tree over in QM_SRC / QM_HARNESS. A hardcoded repo would
# read the LIVE tree instead, so a green mutant could prove bytes nobody ships.
SRC = os.environ.get("QM_SRC", SRC)
HARNESS = os.environ.get("QM_HARNESS", HARNESS)
MUTANTS = [
    ("A-filled-accent-rectangle-restored", [
        # (the pattern carries the `if accentBorder` line: the bulk bar's own
        # Make has the same two ground lines, and a mutant has to hit THIS one)
        (M, '        bBg:SetAllPoints(b)\n        if accentBorder then',
            '        bBg:SetAllPoints(b)\n'
            '        if accentBorder then ns.PaintTex(bBg, C.accent, ACT.fill) end\n'
            '        if accentBorder then'),
    ], "there is no Solid behind the CTA in the accent"),
    ("B-accent-border-on-the-ghost-too", [
        (M, '        else\n            AddBorder(b, C.borderControl, px)\n        end',
            '        else\n'
            '            rawset(b, "__border", AddBorder(b, C.accent, px))\n'
            '            rawset(b, "__accentBorder", true)\n'
            '        end'),
    ], "the REFRESH border is C.borderControl"),
    ("C-letterspacing-back-on-the-cta", [
        (M, '        if type(b.label.SetSpacing) == "function" then b.label:SetSpacing(0) end',
            '        if type(b.label.SetSpacing) == "function" then\n'
            '            b.label:SetSpacing(accentBorder and (select(2, b.label:GetFont()) or 8) * 0.06 or 0)\n'
            '        end'),
    ], "...the SAME letterspacing"),
    ("D-cta-height-back-to-32", [
        (M, '        b:SetSize(width, 26)',
            '        b:SetSize(width, accentBorder and 32 or 26)'),
    ], "the CTA is 132x26 and the ghost 92x26"),
    ("E-border-painted-once-never-repainted", [
        (M, '    local edges = type(button) == "table" and rawget(button, "__border") or nil\n    if type(edges) ~= "table" then return end',
            '    local edges = type(button) == "table" and rawget(button, "__border") or nil\n'
            '    if type(edges) ~= "table" then return end\n'
            '    if rawget(button, "__painted") then return end\n'
            '    rawset(button, "__painted", true)'),
    ], "hover takes the BORDER to ACT.hover"),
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
    return proc.stdout + proc.stderr


def fresh_copy(tag):
    dst = MUT + "/qm071-" + tag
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


def counts(out):
    """(PASS lines, FAIL lines, the suite's own end line or None)."""
    lines = out.splitlines()
    return ([l for l in lines if l.startswith("PASS")],
            [l for l in lines if l.startswith("FAIL")],
            END.search(out))


def main():
    if not os.path.isdir(MUT):
        os.makedirs(MUT)
    # QM-252: the UNMUTATED suite first. A suite that cannot finish green proves
    # nothing about a mutant, and mutations.sh reports a refusal by that name
    # (`BASELINE IS NOT GREEN`) instead of reading it as a survivor.
    bout = run_node(fresh_copy("__baseline__"), SUITE)
    bpass, bfail, bend = counts(bout)
    if not bend or bfail or not bpass:
        print("BASELINE IS NOT GREEN  %s"
              % ("the suite stopped before its end line (%d PASS / %d FAIL)"
                 % (len(bpass), len(bfail)) if not bend
                 else "%d FAIL in the unmutated suite" % len(bfail)))
        print("baseline: %d PASS / %d FAIL (end line %s)"
              % (len(bpass), len(bfail), "present" if bend else "MISSING"))
        print("\ncaught=0 survived=0 invalid=%d of %d" % (len(MUTANTS), len(MUTANTS)))
        return 1
    print("baseline: %d PASS / 0 FAIL (the suite reached its end line)" % len(bpass))
    caught = survived = invalid = 0
    for tag, edits, must in MUTANTS:
        root = fresh_copy(tag)
        ok = True
        for rel, old, new in edits:
            if not apply(root, rel, old, new):
                print("APPLY FAILED %-40s (pattern gone from %s)" % (tag, rel))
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
        # QM-252: no end line = the suite stopped mid-file. Whatever it printed
        # before that is not a verdict on this mutant.
        if not END.search(out):
            print("INVALID  %-40s the suite stopped before its end line (%d PASS, %d FAIL)"
                  % (tag, len(passes), len(fails)))
            if run_error:
                print("         " + run_error[0][:170])
            invalid += 1
            continue
        named = [l for l in fails if must in l]
        if fails:
            caught += 1
            state = "CAUGHT  " if named else "CAUGHT? "
            print("%s %-40s %d PASS / %d FAIL  (%s)"
                  % (state, tag, len(passes), len(fails),
                     "named assertion" if named else "NOT the named assertion: " + must))
            for l in (named or fails)[:3]:
                print("         " + l[:170])
        else:
            survived += 1
            print("SURVIVED %-40s %d PASS / 0 FAIL" % (tag, len(passes)))
    print("\ncaught=%d survived=%d invalid=%d of %d"
          % (caught, survived, invalid, len(MUTANTS)))
    return 0 if (survived == 0 and invalid == 0 and caught == len(MUTANTS)) else 1


if __name__ == "__main__":
    sys.exit(main())
