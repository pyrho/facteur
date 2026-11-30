#!/usr/bin/env python3
"""mutate-qm042.py -- prove the QM-042 checks are not vacuous.

QM-042 (the Fill CTA's label clipped its glyph bottoms): the label owns the
button's inner box, is justified MIDDLE, and its size is fitted by measurement.
The promises this script breaks on purpose, one at a time:

  (i)   the label is left with NO height -- the reported bug (the box falls
        back to the theme's line metric, which is shorter than the ink)
  (ii)  the box is shorter than the theme's type -- the fit has to notice and
        step the size down instead of cutting the glyphs
  (iii) the press nudge ignores the margin the box leaves and pushes the ink
        out of the button
  (iv)  the vertical justification is dropped (text rides the box's top edge)
  (v)   the fit's step-down loop is removed (the measurement becomes a no-op)

Each mutant copies src/Quartermaster into scratch/qm-mut/qm042-<n>, changes ONE
thing, and runs ctafit.lua (the suite that owns these promises). A mutant counts
as CAUGHT only when a real ``FAIL`` line naming the expected check appears;
``0 PASS / 0 FAIL`` is SUITE-DID-NOT-RUN, a pattern that no longer exists is
INVALID, and a suite that ends in ``RUN error`` is RUN-ERROR -- never "caught".

    python3 tools/harness/mutate-qm042.py [--keep]
"""
import os
import shutil
import subprocess
import sys

REPO = r"C:\Users\black\wow-addons\quartermaster"
SRC = os.path.join(REPO, "src", "Quartermaster")
HARNESS = os.path.join(REPO, "tools", "harness")
SCRATCH = r"C:\Users\black\AppData\Local\hermes\profiles\mcnabb\cache\scratch"
NODE = r"C:\Users\black\AppData\Local\hermes\tools\node-26.12.1-win32-x64"
MODULES = os.path.join(SCRATCH, "luacheck", "node_modules")
MUTROOT = os.path.join(SCRATCH, "qm-mut")
SUITE = "ctafit.lua"

MAIN = os.path.join("UI", "Main.lua")

SET_HEIGHT = "        b.label:SetHeight(box)\n"
BOX = "        local box = 32 - 2 * px\n"
PRESS = '        rawset(b, "pressY", -math.min(1, (32 - box) / 2))\n'
JUSTIFY_V = '        b.label:SetJustifyV("MIDDLE")\n'
STEP_DOWN = "    while size - 0.5 >= floor do\n"

# (name, file, original, replacement, expected FAIL text, what it breaks)
MUTANTS = [
    ("i no-height-on-the-label", MAIN,
     SET_HEIGHT,
     "        -- MUTANT: the label is left with no height (the reported bug)\n",
     "the ink is no taller than the label box",
     "the box falls back to the theme's line metric; the outlined ink is cut"),
    ("ii box-shorter-than-the-type", MAIN,
     BOX,
     "        local box = 12   -- MUTANT: a box shorter than the theme's ink\n",
     "the theme's 10.5px size fits this client",
     "10.5px never fits the box, so the CTA silently drops a step"),
    ("iii press-outside-the-button", MAIN,
     PRESS,
     '        rawset(b, "pressY", -4)   -- MUTANT: the margin is ignored\n',
     "the label box sits inside the button (press",
     "the pressed state pushes the glyph box 2px out of the button"),
    ("iv no-vertical-justify", MAIN,
     JUSTIFY_V,
     "        -- MUTANT: no vertical justification, text rides the box's top\n",
     "the label is vertically justified MIDDLE",
     "a taller box leaves the text at its top edge, not centred"),
    ("v no-step-down-loop", MAIN,
     STEP_DOWN,
     "    while false do   -- MUTANT: the fit never measures a smaller step\n",
     "a string too wide for the label steps the size DOWN",
     "a string that does not fit keeps clipping instead of shrinking"),
]


def run_suite(addon_dir):
    env = dict(os.environ)
    env["PATH"] = NODE + os.pathsep + env.get("PATH", "")
    env["NODE_PATH"] = MODULES
    proc = subprocess.run(
        ["node", "run.js", addon_dir.replace("/", "\\"), "harness.lua", SUITE],
        cwd=HARNESS, env=env, capture_output=True, text=True, timeout=600)
    return proc.stdout + proc.stderr


def score(out_text):
    passes = sum(1 for l in out_text.splitlines() if l.startswith("PASS"))
    fails = [l for l in out_text.splitlines() if l.startswith("FAIL")]
    return passes, fails


def main():
    keep = "--keep" in sys.argv
    os.makedirs(MUTROOT, exist_ok=True)

    base_dir = os.path.join(MUTROOT, "qm042-base")
    if os.path.isdir(base_dir):
        shutil.rmtree(base_dir)
    shutil.copytree(SRC, base_dir)
    base_pass, base_fail = score(run_suite(base_dir))
    print("baseline %-12s %d PASS / %d FAIL" % (SUITE, base_pass, len(base_fail)))
    if base_fail or base_pass == 0:
        print("BASELINE IS NOT GREEN -- refusing to score mutants")
        for line in base_fail[:5]:
            print("   " + line[:160])
        return 2
    if not keep:
        shutil.rmtree(base_dir, ignore_errors=True)

    caught = 0
    missed = []
    for i, (name, rel, old, new, expect, why) in enumerate(MUTANTS, 1):
        work = os.path.join(MUTROOT, "qm042-%02d" % i)
        if os.path.isdir(work):
            shutil.rmtree(work)
        shutil.copytree(SRC, work)
        path = os.path.join(work, rel)
        with open(path, "r", encoding="utf-8", newline="") as fh:
            text = fh.read()
        if old not in text:
            print("%-34s INVALID  (pattern not found in %s)" % (name, rel))
            missed.append(name)
            continue
        with open(path, "w", encoding="utf-8", newline="") as fh:
            fh.write(text.replace(old, new, 1))

        out_text = run_suite(work)
        passes, fails = score(out_text)
        if passes == 0 and not fails:
            print("%-34s SUITE-DID-NOT-RUN  (%s)" % (name, why))
            tail = out_text.strip().splitlines()
            if tail:
                print("   " + tail[-1][:200])
            missed.append(name)
            continue
        named = [l for l in fails if expect in l]
        if named:
            caught += 1
            print("%-34s CAUGHT  %-3d FAIL  named: %s" % (name, len(fails), named[0][:120]))
        elif fails:
            print("%-34s WRONG-FAIL (%d) -- expected %r, got: %s"
                  % (name, len(fails), expect, fails[0][:110]))
            for line in fails[:3]:
                print("     " + line[:150])
            missed.append(name)
        else:
            if "RUN error" in out_text:
                print("%-34s RUN-ERROR (%d PASS, no named FAIL) -- the suite aborted: %s"
                      % (name, passes, [l for l in out_text.splitlines() if "RUN error" in l][0][:140]))
            else:
                print("%-34s SURVIVED (%d PASS) -- %s" % (name, passes, why))
            missed.append(name)
        if not keep:
            shutil.rmtree(work, ignore_errors=True)

    print("\n%d of %d mutants CAUGHT" % (caught, len(MUTANTS)))
    if missed:
        print("not caught: " + ", ".join(missed))
    return 0 if caught == len(MUTANTS) else 1


if __name__ == "__main__":
    sys.exit(main())
